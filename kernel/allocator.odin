package kernel

import "../page_allocator"
import "base:intrinsics"
import "base:runtime"
import "core:mem/tlsf"

kallocator_globals: struct {
	kallocator: runtime.Allocator,
	_backing_allocator_data: tlsf.Allocator,
	_backing_allocator: runtime.Allocator,
	_lock: Spinlock,
	_page_tree: page_allocator.Page_Range_Tree,
	_kernel_virtual_page_tree: page_allocator.Page_Range_Tree,
	using flags: bit_field u64 {
		kallocator_initialized: bool|1,
		page_allocator_initialized: bool|1,
	}
}

VirtualPhysicalPagesPair :: struct {
	physical: struct #raw_union {
		uintptr: uintptr,
		rawptr: rawptr,
		u64: u64,
	},
	virtual: struct #raw_union {
		uintptr: uintptr,
		rawptr: rawptr,
		u64: u64,
	},
	log2_page_size: u64,
}

// I guess this thing has a limit of a 32 bit address space, so 4GB+ buffers. sad.
// It can work with the kernel's ~254MB identity mapped heap though.
init_kernel_allocator :: proc(backing_buffer: []u8) {
	err := tlsf.init_from_buffer(&kallocator_globals._backing_allocator_data, backing_buffer)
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

alloc_single_page :: proc() -> (page_base: rawptr, success: bool) {
	return page_allocator.alloc_single_page(&kallocator_globals._page_tree)
}

alloc_2_exp_n_pages :: proc(log_2_page_count: u64) -> (page_base: rawptr, success: bool) {
	return page_allocator.alloc_2_exp_n_pages(&kallocator_globals._page_tree, log_2_page_count)
}

free_single_page :: proc(page_base: rawptr) -> (error: runtime.Allocator_Error) {
	return page_allocator.free_single_page(&kallocator_globals._page_tree, page_base)
}

free_2_exp_n_pages :: proc(page_base: rawptr, log_2_page_count: u64) -> (error: runtime.Allocator_Error) {
	return page_allocator.free_2_exp_n_pages(&kallocator_globals._page_tree, page_base, log_2_page_count)
}

// does not update page tables. you do that yourself. If you're requested a weird size, then LOL
allocate_virtual_physical_pair :: proc(log2_page_size: u64) -> (pages: VirtualPhysicalPagesPair, error: runtime.Allocator_Error) {
	success: bool
	pages.log2_page_size = 1 << log2_page_size
	pages.physical.rawptr, success = page_allocator.alloc_2_exp_n_pages(&kallocator_globals._page_tree, log2_page_size)
	if !success {
		return pages, .Out_Of_Memory
	}
	pages.virtual.rawptr, success = page_allocator.alloc_2_exp_n_pages(&kallocator_globals._kernel_virtual_page_tree, log2_page_size)
	if !success {
		return pages, .Out_Of_Memory
	}
	return pages, .None
}