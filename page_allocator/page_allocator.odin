package page_allocator
import "base:intrinsics"
import "base:runtime"
import "core:mem"

// Supports some number of address bits which is 9n + 12 for n >= 1. This matches with x86-64 paging levels.
// That's not to say this wouldn't work on CPUs with other addressing, but it's not designed for that.
// Stores allocated memory blocks as a recursive bitmap covering the entire address range.
// Assuming that for byte ranges provided, only the lowest N bits are set in the address. On x86-64 this will usually be 48 or 57.

// Data structure:
//	We mark a range with fully free (0), fully used (3), or split (1)
//	so each higher level is 512 entries x 2 bits per entry = 1024 bits.
//	for each bit pair marked as split, there is one entry in the splits array pointing to the next level down. The splits array has len() == count of splits.
//	Leaf nodes store 512 bits, one for each page, 0 for free, and 1 for not-free.

// Metadata is allocated with a separate allocator so that this can avoid intruding on the memory pool it allocates from.
// This allows allocating out chunks of volatile memory, block devices, unmapped RAM, or anything else where writing to an arbitrary address without setup might not be valid.

// known limitations:
//	Allocations and frees must have a size which is a power of two, and must be aligned to their size.
//	The minimum allocation size is 4096 bytes.
//	Failures of the backing metadata allocator might cause allocations or frees to fail, or to fail partially
//	Poor multithreaded performance (the entire tree is locked at once)
//	The allocator assumes the entire range it is initialized with could be used. If your backing buffer is of size 2^25, you have to initialize it with 30 address bits.

// If you absolutely must allocate exactly 50 contiguous pages, you can do that by allocating 64 then freeing the trailing 8 + 4 + 2 pages in individual free calls.
// If you want to represent something on a granularity other than 4096, you can shift the output pointer right by 12.

u512x2 :: distinct [16]u64
u512 :: distinct [8]u64
u512_index_mask :: #force_inline proc(#any_int i: u64) -> (index: u64, mask: u64) {
	return i >> 6, 1 << (i & 0x3f)
}
u512_index_mask_shift :: #force_inline proc(#any_int i: u64) -> (index: u64, mask_shift: u64) {
	return i >> 6, (i & 0x3f)
}
u512x2_index_mask :: #force_inline proc(#any_int i: u64) -> (index: u64, mask: u64) {
	return i >> 5, 3 << (2*(i & 0x1f))
}
u512x2_index_mask_shift :: #force_inline proc(#any_int i: u64) -> (index: u64, mask_shift: u64) {
	return i >> 5, 2*(i & 0x1f)
}
u512_shr :: proc(x: u512, shift: u64) -> (res:u512) {
	write := 0
	for read := shift; read < 512; read,write = read+1,write+1 {
		read_index, read_mask := u512_index_mask(read)
		if x[read_index] & read_mask != 0 {
			write_index, write_mask := u512_index_mask(write)
			res[write_index] |= write_mask
		}
	}
	return
}
u512x2_shr :: proc(x: u512x2, shift: u64) -> (res:u512x2) {
	write := 0
	for read := shift; read < 512; read,write = read+1,write+1 {
		read_index, read_mask := u512x2_index_mask(read)
		if x[read_index] & read_mask != 0 {
			write_index, write_mask := u512x2_index_mask(write)
			res[write_index] |= write_mask
		}
	}
	return
}
u512_shl :: proc(x: u512, shift: u64) -> (res:u512) {
	read := 0
	for write := shift; write < 512; read,write = read+1,write+1 {
		read_index, read_mask := u512_index_mask(read)
		if x[read_index] & read_mask != 0 {
			write_index, write_mask := u512_index_mask(write)
			res[write_index] |= write_mask
		}
	}
	return
}
u512x2_shl :: proc(x: u512x2, shift: u64) -> (res:u512x2) {
	read := 0
	for write := shift; write < 512; read,write = read+1,write+1 {
		read_index, read_mask := u512x2_index_mask(read)
		if x[read_index] & read_mask != 0 {
			write_index, write_mask := u512x2_index_mask(write)
			res[write_index] |= write_mask
		}
	}
	return
}
u512_2pow_m1 :: proc(x: u64) -> (res: u512) {
	for i in 0..<x {
		ind, mask := u512_index_mask(i)
		res[ind] |= mask
	}
	return
}
u512x2_2pow_m1 :: proc(x: u64) -> (res: u512x2) {
	for i in 0..<x {
		ind, mask := u512x2_index_mask(i)
		res[ind] |= mask
	}
	return
}

// not a tagged union because tagged union suggests that leaves are valid on any level. Leaves are only valid when shift == 0
Page_Range_Subnode_Pointer :: struct #raw_union {
	node: ^Page_Range_Tree_Node,
	leaf: ^Page_Range_Tree_Leaf,
	ptr: rawptr,
}
Page_Range_Tree_Node :: struct {
	log2_max_contiguous_aligned_block_size: u64,
	alloc_bits: u512x2,
	splits: [dynamic]Page_Range_Subnode_Pointer
}
// both variants put log2_max_contiguous_aligned_block_size at the same offset, so we don't need to check the variant to use it
Page_Range_Tree_Leaf :: struct {
	log2_max_contiguous_aligned_block_size: u64,
	alloc_bits: u512 //index this with the last 9 bits
}
Page_Range_Tree :: struct {
	root: Page_Range_Tree_Node,
	address_bits: u64,
	lock: rawptr,
	lock_proc: proc(lock: ^rawptr),
	unlock_proc: proc(lock: ^rawptr),
}
// not actually used since bit packing means we can't represent an array of these, but just illustrative of how the packed bits work
Page_Node_Status :: enum u8 {
	FREE = 0,
	SPLIT = 1,
	FULL = 3,
}

init_page_allocator :: proc(tree: ^Page_Range_Tree, ranges: [][]u8, lock_proc, unlock_proc: proc(^rawptr), address_bits: u64 = 48) -> (runtime.Allocator_Error) {
	tree.root.alloc_bits = ALL_SET_U64
	tree.root.log2_max_contiguous_aligned_block_size = 0
	tree.address_bits = address_bits
	tree.lock_proc = lock_proc
	tree.unlock_proc = unlock_proc
	unlock_proc(&tree.lock)
	assert((address_bits - 12) % 9 == 0)
	assert(address_bits >= 21)
	for range in ranges {
		range_min_addr := uintptr(raw_data(range))
		range_len := uintptr(len(range))
		assert(range_min_addr & 0xfff == 0)
		assert(range_len & 0xfff == 0)
		page_base := range_min_addr >> 12
		page_length := range_len >> 12
		_page_tree_free_range(Page_Range_Subnode_Pointer{node = &tree.root}, page_base, page_base + page_length, address_bits - 21) or_return
	}
	return .None
}

_free_page_tree_root_children :: proc(tree: ^Page_Range_Tree) {
	if tree.address_bits > 21 {
		// the root itself can't be freed because it's not allocated. It lives inside the tree.
		for split in tree.root.splits {
			// minus 30 because 30 = 9 node bits + 9 leaf bits + 12 page offset bits
			_rec_free_tree(split, tree.address_bits - 30)
		}
	}
	delete(tree.root.splits)
	tree.root.splits = nil
}

destroy_page_allocator :: proc(tree: ^Page_Range_Tree) {
	_free_page_tree_root_children(tree)
	tree.root.alloc_bits = ALL_SET_U64
	tree.root.log2_max_contiguous_aligned_block_size = 0
	tree.lock = {}
	tree.lock_proc = nil
	tree.unlock_proc = nil
}

_scan_for_split_index :: proc(bits: ^u512x2, index: uintptr) -> (split_index: int) {
	word_count, shift := u512x2_index_mask_shift(index)
	final_mask := (u64(1) << shift) - 1
	for i :u64= 0; i < word_count; i += 1 {
		w := bits[i]
		 // AND together where the even index bit is 1 and ODD index bit is 0. (split)
		splits_mask := (w & 0x5555555555555555) & ~(w >> 1)
		split_index += int(intrinsics.count_ones(splits_mask))
	}
	if shift != 0 {
		w := bits[word_count]
		splits_mask := (w & 0x5555555555555555) & ~(w >> 1) & final_mask
		split_index += int(intrinsics.count_ones(splits_mask))
	}
	return
}


_rec_free_tree :: proc(tree: Page_Range_Subnode_Pointer, shift: u64) {
	if shift != 0 {
		for split in tree.node.splits {
			_rec_free_tree(split, shift - 9)
		}
		delete(tree.node.splits)
	}
	free(tree.ptr)
}

ALL_SET_U64 :: 0xffffffffffffffff

_make_lower :: proc(shift: u64, freed: bool) -> (lower: rawptr, error: runtime.Allocator_Error){
	if shift == 9 {
		leaf := new(Page_Range_Tree_Leaf) or_return
		if !freed {
			leaf.alloc_bits = ALL_SET_U64
		} else {
			leaf.log2_max_contiguous_aligned_block_size = shift
		}
		lower = leaf
	} else {
		node := new(Page_Range_Tree_Node) or_return
		if !freed {
			node.alloc_bits = ALL_SET_U64
		} else {
			node.log2_max_contiguous_aligned_block_size = shift
		}
		lower = node
	}
	return
}

_page_tree_free_range :: proc(tree_node: Page_Range_Subnode_Pointer, start, end: uintptr, shift: u64) -> (error: runtime.Allocator_Error) {
	if start == end {
		return
	}
	if shift != 0 {
		root := tree_node.node
		free_block: {
			aligned_start := mem.align_forward_uintptr(start, 1<<shift)
			aligned_end := mem.align_backward_uintptr(end, 1<<shift)
	
			if aligned_start > aligned_end {
				i := start >> shift
				index, mask_shift := u512x2_index_mask_shift(i)
				was := (root.alloc_bits[index] >> mask_shift) & 0x03
				if was != 0 {
					dyn_index := _scan_for_split_index(&root.alloc_bits, i)
					if was == 3 {
						lower, lower_error := _make_lower(shift, false)
						if lower_error != .None {
							error = lower_error
							break free_block
						}
						_, inject_error := inject_at(&root.splits, dyn_index, Page_Range_Subnode_Pointer{ptr = lower})
						if inject_error != .None {
							free(lower)
							error = inject_error
							break free_block
						}
						root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
						error = _page_tree_free_range(root.splits[dyn_index], start - (i << shift), end - (i << shift), shift - 9)
					} else if was == 1 {
						error = _page_tree_free_range(root.splits[dyn_index], start - (i << shift), end - (i << shift), shift - 9)
					}
					child_full := shift == 9 ? (root.splits[dyn_index].leaf.alloc_bits == ALL_SET_U64) : (root.splits[dyn_index].node.alloc_bits == ALL_SET_U64)
					child_empty := shift == 9 ? (root.splits[dyn_index].leaf.alloc_bits == 0) : (root.splits[dyn_index].node.alloc_bits == 0)
					if child_empty {
						root.alloc_bits[index] = root.alloc_bits[index] & ~(0b11 << mask_shift)
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					} else if child_full {
						root.alloc_bits[index] = root.alloc_bits[index] | (0b11 << mask_shift)
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					} else {
						root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
					}
					break free_block
				}
			}
	
			for i := aligned_start>>shift; i < aligned_end>>shift; i+= 1 {
				index, mask_shift := u512x2_index_mask_shift(i)
				was := (root.alloc_bits[index] >> mask_shift) & 0x03
				if was == 1 {
					dyn_index := _scan_for_split_index(&root.alloc_bits, i)
					_rec_free_tree(root.splits[dyn_index], shift - 9)
					ordered_remove(&root.splits, dyn_index)
				}
				root.alloc_bits[index] &= ~(0b11 << mask_shift)
			}
	
			if aligned_start != start {
				i := start >> shift
				index, mask_shift := u512x2_index_mask_shift(i)
				was := (root.alloc_bits[index] >> mask_shift) & 0x03
				dyn_index := _scan_for_split_index(&root.alloc_bits, i)
				if was == 3 {
					lower, lower_error := _make_lower(shift, false)
					if lower_error != .None {
						error = lower_error
						break free_block
					}
					_, inject_error := inject_at(&root.splits, dyn_index, Page_Range_Subnode_Pointer{ptr = lower})
					if inject_error != .None {
						free(lower)
						error = inject_error
						break free_block
					}
					root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
					error = _page_tree_free_range(root.splits[dyn_index], start - (i << shift), aligned_start - (i << shift), shift - 9)
				} else if was == 1 {
					error = _page_tree_free_range(root.splits[dyn_index], start - (i << shift), aligned_start - (i << shift), shift - 9)
				}
				if was != 0 {
					child_empty := shift == 9 ? root.splits[dyn_index].leaf.alloc_bits == 0 : root.splits[dyn_index].node.alloc_bits == 0
					child_full := shift == 9 ? root.splits[dyn_index].leaf.alloc_bits == ALL_SET_U64 : root.splits[dyn_index].node.alloc_bits == ALL_SET_U64
					if child_empty {
						root.alloc_bits[index] &= ~(0b11 << mask_shift)
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					} else if child_full {
						root.alloc_bits[index] |= 0b11 << mask_shift
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					}
				}
			}
	
			if aligned_end != end {
				i := aligned_end >> shift
				index := i >> 5
				mask_shift := 2*(i & 0x1f)
				was := (root.alloc_bits[index] >> mask_shift) & 0x03
				dyn_index := _scan_for_split_index(&root.alloc_bits, i)
				if was == 3 {
					lower, lower_error := _make_lower(shift, false)
					if lower_error != .None {
						error = lower_error
						break free_block
					}
					_, inject_error := inject_at(&root.splits, dyn_index, Page_Range_Subnode_Pointer{ptr = lower})
					if inject_error != .None {
						free(lower)
						error = inject_error
						break free_block
					}
					root.alloc_bits[index] = (root.alloc_bits[index] & ~(0b11 << mask_shift)) | (0b01 << mask_shift)
					error = _page_tree_free_range(root.splits[dyn_index], aligned_end - (i << shift), end - (i << shift), shift - 9)
				} else if was == 1 {
					error = _page_tree_free_range(root.splits[dyn_index], aligned_end - (i << shift), end - (i << shift), shift - 9)
				}
				if was != 0 {
					child_empty := shift == 9 ? root.splits[dyn_index].leaf.alloc_bits == 0 : root.splits[dyn_index].node.alloc_bits == 0
					child_full := shift == 9 ? root.splits[dyn_index].leaf.alloc_bits == ALL_SET_U64 : root.splits[dyn_index].node.alloc_bits == ALL_SET_U64
					if child_empty {
						root.alloc_bits[index] &= ~(0b11 << mask_shift)
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					} else if child_full {
						root.alloc_bits[index] |= 0b11 << mask_shift
						_rec_free_tree(root.splits[dyn_index], shift - 9)
						ordered_remove(&root.splits, dyn_index)
					}
				}
			}
		}
		if root.alloc_bits == 0 {
			for split in root.splits {
				_rec_free_tree(split, shift - 9)
			}
			delete(root.splits)
			root.splits = nil
		}
	} else {
		for i := start; i < min(end, 512); i += 1 {
			index := i >> 6
			tree_node.leaf.alloc_bits[index] &= ~(1<<(i & 0x3f))
		}
	}
	_recalculate_maximum_suballocation_size(tree_node, shift)
	return
}

_calc_max_aligned_run_log2 :: proc(#any_int start, end: uint) -> (res: u64) {
	if start == end {
		return 0
	}
	for trial in uint(0)..=9 {
		alignment :uint= 1<<trial
		start := mem.align_forward_uint(start, alignment)
		end := mem.align_backward_uint(end, alignment)
		if end > start {
			res = auto_cast trial
		} else {
			break
		}
	}
	return
}

_recalculate_maximum_suballocation_size :: proc(node: Page_Range_Subnode_Pointer, shift: u64) {
	max_run_log2 :u64= 0
	current_run_start: u64 = 0
	if shift > 0 {
		root := node.node
		max_child_run_log2 :u64= 0
		// differentiates between max_run_log2=0 meaning
		found_empty_block: bool = false 
		child_index := 0
		for i in u64(0)..<512 {
			index, mask_shift := u512x2_index_mask_shift(i)
			status := (root.alloc_bits[index] >> mask_shift) & 3
			if status == 3 {
				max_run_log2 = max(max_run_log2, _calc_max_aligned_run_log2(current_run_start, i))
				current_run_start = i + 1
			}
			if status == 1 {
				max_child_run_log2 = max(max_child_run_log2, root.splits[child_index].node.log2_max_contiguous_aligned_block_size)
				child_index += 1
				max_run_log2 = max(max_run_log2, _calc_max_aligned_run_log2(current_run_start, i))
				current_run_start = i + 1
			}
			if status == 0 {
				found_empty_block = true
			}
		}
		max_run_log2 = max(max_run_log2, _calc_max_aligned_run_log2(current_run_start, 512))
		if found_empty_block {
			root.log2_max_contiguous_aligned_block_size = max_run_log2 + shift
		} else {
			root.log2_max_contiguous_aligned_block_size = max_child_run_log2
		}
	} else {
		leaf := node.leaf
		for i in u64(0)..<512 {
			index, mask_shift := u512_index_mask_shift(i)
			status := (leaf.alloc_bits[index] >> mask_shift) & 1
			if status == 1 {
				max_run_log2 = max(max_run_log2, _calc_max_aligned_run_log2(current_run_start, i))
				current_run_start = i + 1
			}
			if status == 0 {
			}
		}
		max_run_log2 = max(max_run_log2, _calc_max_aligned_run_log2(current_run_start, 512))
		leaf.log2_max_contiguous_aligned_block_size = max_run_log2
	}
}

alloc_single_page :: proc(tree: ^Page_Range_Tree) -> (page_base: rawptr, success: bool) {
	return alloc_2_exp_n_pages(tree, 0)
}

alloc_2_exp_n_pages :: proc(tree: ^Page_Range_Tree, log_2_page_count: u64) -> (page_base: rawptr, success: bool) {
	tree.lock_proc(&tree.lock)
	res, ok := _alloc_page_rec({node = &tree.root}, tree.address_bits - 21, log_2_page_count)
	tree.unlock_proc(&tree.lock)
	return rawptr(uintptr(res << 12)), ok
}

_alloc_page_rec :: proc(tree: Page_Range_Subnode_Pointer, shift: u64, log2_page_size: u64) -> (res: u64, success: bool) {
	assert(log2_page_size <= shift + 9)
	if tree.node.log2_max_contiguous_aligned_block_size < log2_page_size {
		return 0, false
	}
	if shift != 0 {
		node := tree.node
		if log2_page_size < shift {
			// the optimal place to put this is in a child the smallest log2_max_contiguous_aligned_block_size which is >= log2_page_size. fallback to children with larger sizes, the final fallback is to entirely free child blocks.
			optimal_child_index :u64= 0
			optimal_split_index :u64= 0
			optimal_log2_size :u64= 0
			split_index :u64= 0
			found := false
			found_small := false
			created_new_split := false
			for i in u64(0)..<512 {
				index, mask_shift := u512x2_index_mask_shift(i)
				status := (node.alloc_bits[index] >> mask_shift) & 3
				if status == 3 {
					continue
				}
				if status == 0 && found_small {
					continue
				}
				if status == 0 {
					found = true
					optimal_child_index = i
					optimal_split_index = split_index
					optimal_log2_size = shift
					continue
				}
				// status is 1
				split_size := node.splits[split_index].node.log2_max_contiguous_aligned_block_size
				if split_size >= log2_page_size && (split_size < optimal_log2_size || !found_small) {
					found = true
					found_small = true
					optimal_child_index = i
					optimal_split_index = split_index
					optimal_log2_size = split_size
					if split_size == log2_page_size {
						break
					}
				}
				split_index += 1
			}
			if !found {
				// should never happen, but sanity check
				return 0, false
			}
			index, mask_shift := u512x2_index_mask_shift(optimal_child_index)
			if !found_small {
				lower, lower_error := _make_lower(shift, true)
				if lower_error != .None {
					return 0, false
				}
				inject_ok := inject_at(&node.splits, optimal_split_index, Page_Range_Subnode_Pointer{ptr = lower})
				if !inject_ok {
					free(lower)
					return 0, false
				}
				created_new_split = true
			}
			sub, sub_ok := _alloc_page_rec(node.splits[optimal_split_index], shift - 9, log2_page_size)
			if !sub_ok {
				if created_new_split {
					_rec_free_tree(node.splits[optimal_split_index], shift - 9)
					ordered_remove(&node.splits, optimal_split_index)
				}
				return 0, false
			}
			node.alloc_bits[index] |= (1 << mask_shift)
			res = sub + (optimal_child_index << shift)
			success = true
			child_full := shift == 9 ? node.splits[optimal_split_index].leaf.alloc_bits == ALL_SET_U64 : node.splits[optimal_split_index].node.alloc_bits == ALL_SET_U64
			if child_full {
				_rec_free_tree(node.splits[optimal_split_index], shift - 9)
				ordered_remove(&node.splits, optimal_split_index)
				node.alloc_bits[index] |= (1 << (mask_shift + 1))
			}
		} else {
			pseudo_log2_page_size := log2_page_size - shift
			requested_alignment := u64(1 << pseudo_log2_page_size)
			requested_mask := u512x2_2pow_m1(requested_alignment)
			poll_positions := u64(512 >> pseudo_log2_page_size)
			for poll_position:u64=0; poll_position < poll_positions; {
				test_mask := u512x2_shl(requested_mask, poll_position * requested_alignment)
				if node.alloc_bits & test_mask == 0 {
					node.alloc_bits |= test_mask
					res = u64(poll_position * requested_alignment) << shift
					success = true
					break
				}
				poll_position += 1
			}
		}
		if node.alloc_bits == ALL_SET_U64 {
			for split in node.splits {
				_rec_free_tree(split, shift - 9)
			}
			delete(node.splits)
			node.splits = nil
		}
	} else {
		tree := tree.leaf
		if log2_page_size == 0 {
			//fast path for a single page. We can skip scanning with an intrinsic
			for &bits, index in tree.alloc_bits {
				if bits != ALL_SET_U64 {
					n := u64(intrinsics.count_trailing_ones(bits))
					bits |= (1 << n)
					res = u64(index) * 64 + n
					success = true
					break
				}
			}
		} else {
			requested_alignment := u64(1 << log2_page_size)
			requested_mask := u512_2pow_m1(requested_alignment)
			poll_positions := u64(512 >> log2_page_size)
			for poll_position:u64=0; poll_position < poll_positions; {
				test_mask := u512_shl(requested_mask, poll_position * requested_alignment)
				if tree.alloc_bits & test_mask == 0 {
					tree.alloc_bits |= test_mask
					res = u64(poll_position * requested_alignment)
					success = true
					break
				}
				poll_position += 1
			}
		}
	}
	_recalculate_maximum_suballocation_size(tree, shift)
	return
}

free_single_page :: proc(tree: ^Page_Range_Tree, page_base: rawptr) -> (error: runtime.Allocator_Error) {
	return free_2_exp_n_pages(tree, page_base, 0)
}

free_2_exp_n_pages :: proc(tree: ^Page_Range_Tree, page_base: rawptr, log_2_page_count: u64) -> (error: runtime.Allocator_Error) {
	base := uintptr(page_base)
	assert(base % 0x1000 == 0)
	tree.lock_proc(&tree.lock)
	error = _page_tree_free_range({node = &tree.root}, base >> 12, (base >> 12) + (1 << log_2_page_count), tree.address_bits - 21)
	tree.unlock_proc(&tree.lock)
	return
}