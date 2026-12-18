package kernel

import "base:intrinsics"
import "core:mem"
import "core:slice"
import "base:runtime"
import "core:mem/tlsf"

kallocator_globals: struct {
	kallocator: runtime.Allocator,
	_backing_allocator_data: tlsf.Allocator,
	_backing_allocator: runtime.Allocator,
	_lock: Spinlock,
	_page_tree: PageRangeTree,
	using flags: bit_field u64 {
		kallocator_initialized: bool|1,
		page_allocator_initialized: bool|1,
	}
}

// I guess this thing has a limit of a 32 bit address space, so 4GB+ buffers. sad.
// It can work with the kernel's ~254MB identity mapped heap though.
init_kernel_allocator :: proc(backing_buffer: RamRange) {
	err := tlsf.init_from_buffer(&kallocator_globals._backing_allocator_data, slice.bytes_from_ptr(auto_cast backing_buffer.min_addr, auto_cast backing_buffer.length))
	assert(err == .None)
	kallocator_globals._backing_allocator = tlsf.allocator(&kallocator_globals._backing_allocator_data)
	kallocator_globals.kallocator = {
		data = nil,
		procedure = proc(allocator_data: rawptr, mode: runtime.Allocator_Mode, size, alignment: int, old_memory: rawptr, old_size: int, location: runtime.Source_Code_Location = #caller_location) -> ([]byte, runtime.Allocator_Error) {
			allocator_data := kallocator_globals._backing_allocator.data
			assert(kallocator_globals.kallocator_initialized)
			#partial switch mode {
				case .Query_Features: fallthrough
				case .Query_Info:
					return kallocator_globals._backing_allocator.procedure(allocator_data, mode, size, alignment, old_memory, old_size, location)
				case:
					spin_lock_guard(&kallocator_globals._lock)
					res, err := kallocator_globals._backing_allocator.procedure(allocator_data, mode, size, alignment, old_memory, old_size, location)
					assert(err == nil)
					return res, err
			}
		}
	}

	kallocator_globals.kallocator_initialized = true
}


// we could "theoretically" support up to 2^48 address bits, 256TB. (Not really, but let's go with it for now.)
// Cutting off the 12 offset bits, that's 36 bits for the page. 
// A cache line fits 512 bits. So each leaf "chunk" can be 9 bits. 27 bits remain.
// We can mark a range with fully free (0), fully used (3), or subdivide it (1)
// so each higher level is 1024 bits + some allocation used for subdivisions.

PageRangeTree :: struct {
	root: PageRangeTreeL3,
	lock: Spinlock
}
PageNodeStatus :: enum u8 {
	FREE = 0,
	SPLIT = 1,
	FULL = 3,
}
PageRangeTreeL3 :: struct {
	alloc_bits: [16]u64,
	splits: [dynamic]^PageRangeTreeL2, //index this with up to 9 bits
}
PageRangeTreeL2 :: struct {
	alloc_bits: [16]u64,
	splits: [dynamic]^PageRangeTreeL1, //index this with up to 9 bits
}
PageRangeTreeL1 :: struct {
	alloc_bits: [16]u64,
	splits: [dynamic]^PageRangeTreeLeaf, //index this with up to 9 bits
}
PageRangeTreeLeaf :: struct {
	alloc_bits: [8]u64 //index this with the last 9 bits
}

init_page_allocator :: proc(ranges: []RamRange) {
	kallocator_globals._page_tree.root.alloc_bits = 0xffffffffffffffff
	for range in ranges {
		assert(range.min_addr & 0xfff == 0)
		assert(range.length & 0xfff == 0)
		page_base := range.min_addr >> 12
		page_length := range.length >> 12

		init_page_tree_free_range(&kallocator_globals._page_tree.root, page_base, page_base + page_length, 27)
	}
	kallocator_globals.page_allocator_initialized = true
}

@(private="file")
scan_for_split_index :: proc(bits: ^[16]u64, index: uintptr) -> (split_index: int) {
	for i :uintptr= 0; i < index; i += 1 {
		index := i >> 5
		mask_shift := 2*(i & 0x1f)
		was := (bits[index] >> mask_shift) & 0x03
		if was == 1 {
			split_index += 1
		}
	}
	return
}

@(private="file")
rec_free_tree :: proc(tree: ^$T) {
	when T == PageRangeTreeLeaf {
		free(tree)
	} else {
		for split in tree.splits {
			rec_free_tree(split)
		}
		delete(tree.splits)
		free(tree)
	}
}

@(private="file")
init_page_tree_free_range :: proc(root: ^$T, start, end: uintptr, shift: uintptr) {
	LEVEL_DOWN ::
		PageRangeTreeL2 when T == PageRangeTreeL3 else
		PageRangeTreeL1 when T == PageRangeTreeL2 else
		PageRangeTreeLeaf when T == PageRangeTreeL1 else int

	when T != PageRangeTreeLeaf {
		#assert(LEVEL_DOWN != int)
		if start == end {
			return
		}
		aligned_start := mem.align_forward_uintptr(start, 1<<shift)
		aligned_end := mem.align_backward_uintptr(end, 1<<shift)

		if aligned_start > aligned_end {
			i := start >> shift
			index := i >> 5
			mask_shift := 2*(i & 0x1f)
			was := (root.alloc_bits[index] >> mask_shift) & 0x03
			dyn_index := scan_for_split_index(&root.alloc_bits, i)
			if was == 3 {
				lower := new(LEVEL_DOWN)
				lower.alloc_bits = 0xffffffffffffffff
				root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
				inject_at(&root.splits, dyn_index, lower)
				init_page_tree_free_range(root.splits[dyn_index], start - (i << shift), end - (i << shift), shift - 9)
			} else if was == 1 {
				init_page_tree_free_range(root.splits[dyn_index], start - (i << shift), end - (i << shift), shift - 9)
			}
			return
		}

		for i := aligned_start>>shift; i < aligned_end>>shift; i+= 1 {
			index := i >> 5
			mask_shift := 2*(i & 0x1f)
			was := (root.alloc_bits[index] >> mask_shift) & 0x03
			if was == 1 {
				dyn_index := scan_for_split_index(&root.alloc_bits, i)
				rec_free_tree(root.splits[dyn_index])
				ordered_remove(&root.splits, dyn_index)
			}
			root.alloc_bits[index] &= ~(0b11 << mask_shift)
		}

		if aligned_start != start {
			i := start >> shift
			index := i >> 5
			mask_shift := 2*(i & 0x1f)
			was := (root.alloc_bits[index] >> mask_shift) & 0x03
			dyn_index := scan_for_split_index(&root.alloc_bits, i)
			if was == 3 {
				lower := new(LEVEL_DOWN)
				lower.alloc_bits = 0xffffffffffffffff
				root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
				inject_at(&root.splits, dyn_index, lower)
				init_page_tree_free_range(root.splits[dyn_index], start - (i << shift), aligned_start - (i << shift), shift - 9)
			} else if was == 1 {
				init_page_tree_free_range(root.splits[dyn_index], start - (i << shift), aligned_start - (i << shift), shift - 9)
			}
		}

		if aligned_end != end {
			i := aligned_end >> shift
			index := i >> 5
			mask_shift := 2*(i & 0x1f)
			was := (root.alloc_bits[index] >> mask_shift) & 0x03
			dyn_index := scan_for_split_index(&root.alloc_bits, i)
			if was == 3 {
				lower := new(LEVEL_DOWN)
				lower.alloc_bits = 0xffffffffffffffff
				root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
				inject_at(&root.splits, dyn_index, lower)
				init_page_tree_free_range(root.splits[dyn_index], aligned_end - (i << shift), end - (i << shift), shift - 9)
			} else if was == 1 {
				init_page_tree_free_range(root.splits[dyn_index], aligned_end - (i << shift), end - (i << shift), shift - 9)
			}
		}
	} else {
		if start == end {
			return
		}
		for i := max(0, start); i < min(end, 512); i += 1 {
			index := i >> 6
			root.alloc_bits[index] &= ~(1<<(i & 0x3f))
		}
	}
}

alloc_single_page :: proc() -> (page_base: rawptr, success: bool) {
	spin_lock_guard(&kallocator_globals._page_tree.lock)
	res, ok := alloc_page_rec(&kallocator_globals._page_tree.root, 27)
	return rawptr(res << 12), ok
}

@(private="file")
alloc_page_rec :: proc(tree: ^$T, $shift: uintptr) -> (res: uintptr, success: bool) {
	LEVEL_DOWN ::
		PageRangeTreeL2 when T == PageRangeTreeL3 else
		PageRangeTreeL1 when T == PageRangeTreeL2 else
		PageRangeTreeLeaf when T == PageRangeTreeL1 else int
	when T != PageRangeTreeLeaf {
		for &bits, index in tree.alloc_bits {
			if bits != 0xffffffffffffffff {
				n := uintptr(intrinsics.count_trailing_ones(bits))
				if n%2 == 0 {
					bits |= (1 << n)
					lower := new(LEVEL_DOWN)
					inject_at(&tree.splits, 0, lower)
				}
				sub, sub_ok := alloc_page_rec(tree.splits[0], shift - 9)
				assert(sub_ok)
				val := ((uintptr(index) * 32 + n / 2) << shift) + sub
				if tree.splits[0].alloc_bits == 0xffffffffffffffff {
					rec_free_tree(tree.splits[0])
					ordered_remove(&tree.splits, 0)
					bits |= (1 << n)
				}
				return val, true
			}
		}
		return {}, false
	} else {
		#assert(shift == 0)
		for &bits, index in tree.alloc_bits {
			if bits != 0xffffffffffffffff {
				n := uintptr(intrinsics.count_trailing_ones(bits))
				bits |= (1 << n)
				return uintptr(index) * 64 + n, true
			}
		}
		return {}, false
	}
}

free_single_page :: proc(page_base: rawptr) {
	base := uintptr(page_base)
	assert(base % 0x1000 == 0)
	spin_lock_guard(&kallocator_globals._page_tree.lock)
	init_page_tree_free_range(&kallocator_globals._page_tree.root, base >> 12, (base >> 12) + 1, 27)
}
