package kernel

import "base:runtime"
import "base:intrinsics"
PageMapLevel4 :: struct #align(4096) {
	entries: [512]PageEntryLevel4
}
PageMapEntry :: bit_field u64 {
	present: bool | 1,
	allow_write: bool | 1,
	allow_user_access: bool | 1,
	write_through: bool | 1,
	cache_disable: bool | 1,
	accessed: bool | 1,
	// do not use
	avl: int | 1,
	// do not use
	rsvd: bool | 1,
	avl_2: int | 4,
	next_level_div_4K: u64 | 36 `fmt:"x"`,
	reserved: int | 4,
	avl_3: int | 11,
	execute_disable: bool | 1,
}
PageEntryLevel4 :: distinct PageMapEntry
#assert(size_of(PageMapLevel4) == 4096)
PageMapLevel3 :: struct #align(4096) {
	entries: [512]PageEntryLevel3
}
PageEntryLevel3 :: struct #raw_union {
	large: bit_field u64 {
		present: bool | 1,
		allow_write: bool | 1,
		allow_user_access: bool | 1,
		write_through: bool | 1,
		cache_disable: bool | 1,
		accessed: bool | 1,
		dirty: bool | 1,
		// must be 1
		size: bool | 1,
		global: bool | 1,
		avl: int | 3,
		// should probably be 0
		pat: bool | 1,
		// the address needs to be aligned to 1GB. These are effectively address bits, that must be 0
		rsvd: int | 17,
		base_addr_div1G: u64 | 18 `fmt:"x"`,
		reserved: int | 4,
		avl_2: int | 7,
		pk: int | 4,
		execute_disable: bool | 1,
	},
	small: PageMapEntry
}
#assert(size_of(PageMapLevel3) == 4096)
PageMapLevel2 :: struct #align(4096) {
	entries: [512]PageEntryLevel2
}
PageEntryLevel2 :: struct #raw_union {
	large: bit_field u64 {
		present: bool | 1,
		allow_write: bool | 1,
		allow_user_access: bool | 1,
		write_through: bool | 1,
		cache_disable: bool | 1,
		accessed: bool | 1,
		dirty: bool | 1,
		// must be 1
		size: bool | 1,
		global: bool | 1,
		avl: int | 3,
		pat: bool | 1,
		// must be 0; address must be aligned to 2MB
		rsvd: int | 8,
		base_addr_div2M: u64 | 27 `fmt:"x"`,
		reserved: int | 4,
		avl_2: int | 7,
		pk: int | 4,
		execute_disable: bool | 1,
	},
	small: PageMapEntry
}
#assert(size_of(PageMapLevel2) == 4096)

PageMapLevel1 :: struct #align(4096) {
	entries: [512]PageEntryLevel1
}
PageEntryLevel1 :: bit_field u64 {
	present: bool | 1,
	allow_write: bool | 1,
	allow_user_access: bool | 1,
	write_through: bool | 1,
	cache_disable: bool | 1,
	accessed: bool | 1,
	dirty: bool | 1,
	pat: bool | 1,
	global: bool | 1,
	avl: int | 3,
	base_addr_div4K: u64 | 36 `fmt:"x"`,
	reserved: int | 4,
	avl_2: int | 7,
	pk: int | 4,
	execute_disable: bool | 1,
}
#assert(size_of(PageMapLevel1) == 4096)

read_cr3 :: asm() -> (val: u64) [val = %rax] {
	mov %rax, %cr3
}
write_cr3 :: asm(val: u64) [#volatile, #clobber %rax] {
	mov %rax, val
	mov %cr3, %rax
}

get_page_table_base :: proc "contextless" (sign_extend:=false) -> ^PageMapLevel4 {
	res := (read_cr3() & 0x0000fffffffff000)
	if sign_extend && res & 0x0000800000000000 != 0 {
		res |= 0xffff000000000000
	}
	return transmute(^PageMapLevel4)res
}

swap_page_table_root :: proc(root: ^PageMapLevel4) -> (old: ^PageMapLevel4) {
	old = get_page_table_base()
	assert(uintptr(root) & 0xfff == 0)
	write_cr3(u64(uintptr(root)))
	return
}

PageEntry :: union {PageEntryLevel4, PageEntryLevel3, PageEntryLevel2, PageEntryLevel1}
PageEntryPtr :: union {^PageEntryLevel4, ^PageEntryLevel3, ^PageEntryLevel2, ^PageEntryLevel1}


locate_edge_page_table_entry_of_addr :: proc {
	locate_edge_page_table_entry_of_addr_u64,
	locate_edge_page_table_entry_of_addr_u32,
	locate_edge_page_table_entry_of_addr_int,
	locate_edge_page_table_entry_of_addr_uint,
	locate_edge_page_table_entry_of_addr_uintptr,
	locate_edge_page_table_entry_of_addr_rawptr,
}
locate_edge_page_table_entry_of_addr_u32 :: proc "contextless" (addr: u32)-> (entry: PageEntryPtr) {
	return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_u64 :: proc "contextless" (addr: u64)-> (entry: PageEntryPtr) {
	return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_int :: proc "contextless" (addr: int)-> (entry: PageEntryPtr) {
	return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_uint :: proc "contextless" (addr: uint)-> (entry: PageEntryPtr) {
	return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_uintptr :: proc "contextless" (addr: uintptr)-> (entry: PageEntryPtr) {
	return locate_edge_page_table_entry_of_addr_rawptr(rawptr(addr))
}

AddressBreakdown :: bit_field uintptr {
	offset: uintptr | 12,
	level1: uintptr | 9,
	level2: uintptr | 9,
	level3: uintptr | 9,
	level4: uintptr | 9,
	// could be used for address sizes > 48 bits, but we don't support that.
	// Please don't run a hobbyist OS on your supercomputer with a terabyte of ram.
	signx: i16 | 16,
}
locate_edge_page_table_entry_of_addr_rawptr :: proc "contextless" (addr: rawptr) -> (entry: PageEntryPtr) {
	address := transmute(AddressBreakdown) addr
	level_4 : ^PageMapLevel4 = get_page_table_base()
	level_4_entry := &level_4.entries[address.level4]
	if !level_4_entry.present {
		return level_4_entry
	}
	level_3 := transmute(^PageMapLevel3)(level_4_entry.next_level_div_4K << 12)
	level_3_entry := &level_3.entries[address.level3]
	if level_3_entry.large.size || !level_3_entry.small.present {
		return level_3_entry
	}
	//present but not big
	level_2 := transmute(^PageMapLevel2)(level_3_entry.small.next_level_div_4K << 12)
	level_2_entry := &level_2.entries[address.level2]
	if level_2_entry.large.size || !level_2_entry.small.present {
		return level_2_entry
	}
	level_1 := transmute(^PageMapLevel1)(level_2_entry.small.next_level_div_4K << 12)
	return &level_1.entries[address.level1]
}


CachingSetting :: enum {
	WRITE_BACK,
	WRITE_THROUGH,
	WRITE_COMBINING,
	UNCACHEABLE,
}

cache_bools :: proc "contextless" (setting: CachingSetting)-> (pat: bool, write_through: bool, cache_disable: bool) {
	return setting == .WRITE_COMBINING, setting == .WRITE_THROUGH, setting == .UNCACHEABLE
}

identity_map_page :: proc "preserve/none" (page_index: u64, caching: CachingSetting, allow_execute:=false, allow_write:=true, allow_user_access:=false) {
	addr := page_index << 12
	page_table := locate_edge_page_table_entry_of_addr(addr)
	was_large := false
	switch p in page_table {
		case ^PageEntryLevel4:
			kprint("Allocating L3\n")
			// this can't be large.
			if p.present {
				kprint("panic: missing L4 PT\n")
				hcf()
			}
			page_table, ok := heap_reserve_static(4096, 4096)
			if !ok {
				kprint("panic: failed reserve PT 4\n")
				hcf()
			}
			intrinsics.atomic_store(cast(^u64)p, transmute(u64)PageEntryLevel4{
				present = true,
				allow_write = true,
				allow_user_access = false,
				write_through = false,
				cache_disable = false,
				next_level_div_4K = (transmute(u64)page_table) >> 12,
				execute_disable = true,
			})
			flush_tlb(transmute(rawptr)page_table)
			flush_tlb(transmute(rawptr)addr)
			#must_tail identity_map_page(page_index, caching, allow_execute, allow_write, allow_user_access)
			return
		case ^PageEntryLevel3:
			kprint("Allocating L2")
			new_page := p^
			if p.large.present {
				if p.large.size {
					new_page.large.pat, new_page.large.write_through, new_page.large.cache_disable = cache_bools(caching)
					was_large = true
				} else {
					// this case goes against the contract of `locate_edge_page_table_entry_of_addr`.
					kprint("panic: missing L3 PT\n")
					hcf()
				}
			} else {
				// create a page table to put into this L3 entry.
				page_table, ok := heap_reserve_static(4096, 4096)
				if !ok {
					kprint("panic: failed reserve PT 3\n")
					hcf()
				}
				new_page = PageEntryLevel3{
					small = {
						present = true,
						allow_write = true,
						allow_user_access = false,
						write_through = false,
						cache_disable = false,
						accessed = false,
						next_level_div_4K = (transmute(u64)page_table) >> 12,
						execute_disable = true,
					}
				}
			}
			intrinsics.atomic_store(cast(^u64)p, transmute(u64)new_page)
			flush_tlb(transmute(rawptr)new_page)
			flush_tlb(transmute(rawptr)addr)
			if !was_large {
				#must_tail identity_map_page(page_index, caching, allow_execute, allow_write, allow_user_access)
				return
			}
		case ^PageEntryLevel2:
			kprint("Allocating L1", "\n")
			new_page := p^
			if p.large.present {
				if p.large.size {
					new_page.large.pat, new_page.large.write_through, new_page.large.cache_disable = cache_bools(caching)
					was_large = true
				} else {
					// this case goes against the contract of `locate_edge_page_table_entry_of_addr`.
					kprint("panic: missing L2 PT\n")
					hcf()
				}
			} else {
				// create a page table to put into this L2 entry.
				page_table, ok := heap_reserve_static(4096, 4096)
				if !ok {
					kprint("panic: failed reserve PT 2\n")
					hcf()
				}
				new_page = PageEntryLevel2{
					small = {
						present = true,
						allow_write = true,
						allow_user_access = false,
						write_through = false,
						cache_disable = false,
						accessed = false,
						next_level_div_4K = (transmute(u64)page_table) >> 12,
						execute_disable = true,
					}
				}
				// we need to reprocess this to get down to its layer 1 PT.
			}
			intrinsics.atomic_store(cast(^u64)p, transmute(u64)new_page)
			flush_tlb(transmute(rawptr)new_page)
			flush_tlb(transmute(rawptr)addr)
			if !was_large {
				#must_tail identity_map_page(page_index, caching, allow_execute, allow_write, allow_user_access)
				return
			}
		case ^PageEntryLevel1:
			pat, write_through, cache_disable := cache_bools(caching)
			new_page: PageEntryLevel1 = p^
			if p.present {
				new_page.pat, new_page.write_through, new_page.cache_disable = pat, write_through, cache_disable
			} else {
				new_page = {
					present = true,
					allow_write = allow_write,
					allow_user_access = allow_user_access,
					write_through = write_through,
					cache_disable = cache_disable,
					accessed = false,
					dirty = false,
					pat = pat,
					// ???
					global = false,
					base_addr_div4K = page_index,
					execute_disable = !allow_execute,
				}
			}
			// since this is an identity mapping, we don't allocate the page itself.
			intrinsics.atomic_store(cast(^u64)p, transmute(u64)new_page)
			flush_tlb(transmute(rawptr)addr)
	}
}

insert_new_page :: proc(virtual: uintptr, physical: uintptr, caching: CachingSetting, allow_user_access: bool, allow_execute: bool) -> (page_level_1:^PageEntryLevel1, success: bool, existed: bool) {
	assert(physical & 0xfff == 0)
	breakdown := AddressBreakdown(virtual)
	assert(breakdown.offset == 0)
	base := get_page_table_base()
	level_4_entry := &base.entries[breakdown.level4]
	pt3: ^PageMapLevel3
	pt2: ^PageMapLevel2
	pt1: ^PageMapLevel1
	err: runtime.Allocator_Error
	if !level_4_entry.present {
		pt3, err = new(PageMapLevel3)
		if err != nil do return nil, false, false
		level_4_entry.allow_write = true
		level_4_entry.allow_user_access = true
		level_4_entry.execute_disable = false
		level_4_entry.next_level_div_4K = u64(uintptr(pt3)) >> 12
		intrinsics.atomic_thread_fence(.Seq_Cst)
		level_4_entry.present = true
	} else {
		pt3 = cast(^PageMapLevel3)uintptr(level_4_entry.next_level_div_4K << 12)
	}

	level_3_entry := &pt3.entries[breakdown.level3]
	if !level_3_entry.small.present {
		pt2, err = new(PageMapLevel2)
		if err != nil do return nil, false, false
		level_3_entry.small.allow_write = true
		level_3_entry.small.allow_user_access = true
		level_3_entry.small.execute_disable = false
		level_3_entry.small.next_level_div_4K = u64(uintptr(pt2)) >> 12
		intrinsics.atomic_thread_fence(.Seq_Cst)
		level_3_entry.small.present = true
	} else {
		pt2 = cast(^PageMapLevel2)uintptr(level_3_entry.small.next_level_div_4K << 12)
	}

	level_2_entry := &pt2.entries[breakdown.level2]
	if !level_2_entry.small.present {
		pt1, err = new(PageMapLevel1)
		if err != nil do return nil, false, false
		level_2_entry.small.allow_write = true
		level_2_entry.small.allow_user_access = allow_user_access
		level_2_entry.small.execute_disable = !allow_execute
		level_2_entry.small.next_level_div_4K = u64(uintptr(pt1)) >> 12
		intrinsics.atomic_thread_fence(.Seq_Cst)
		level_2_entry.small.present = true
	} else {
		pt1 = cast(^PageMapLevel1)uintptr(level_2_entry.small.next_level_div_4K << 12)
	}

	level_1_entry := &pt1.entries[breakdown.level1]
	if level_1_entry.present do return level_1_entry, false, true
	level_1_entry.pat, level_1_entry.write_through, level_1_entry.cache_disable = cache_bools(caching)
	level_1_entry.allow_write = true
	level_1_entry.allow_user_access = allow_user_access
	level_1_entry.base_addr_div4K = u64(physical >> 12)
	level_1_entry.execute_disable = !allow_execute
	intrinsics.atomic_thread_fence(.Seq_Cst)
	level_1_entry.present = true
	intrinsics.atomic_thread_fence(.Seq_Cst)
	return level_1_entry, true, false
}