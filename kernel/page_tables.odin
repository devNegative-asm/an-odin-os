package kernel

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

get_page_table_base :: proc() -> ^PageMapLevel4 {
    cr3 :: asm() -> (val: u64) [val = %rax] {
        mov %rax, %cr3
    }
    return transmute(^PageMapLevel4)(cr3() & 0x0000fffffffff000)
}

PageEntry :: union {PageEntryLevel4, PageEntryLevel3, PageEntryLevel2, PageEntryLevel1}
PageEntryPtr :: union {^PageEntryLevel4, ^PageEntryLevel3, ^PageEntryLevel2, ^PageEntryLevel1}


locate_edge_page_table_entry_of_addr :: proc {
    locate_edge_page_table_entry_of_addr_u64,
    locate_edge_page_table_entry_of_addr_int,
    locate_edge_page_table_entry_of_addr_uint,
    locate_edge_page_table_entry_of_addr_uintptr,
    locate_edge_page_table_entry_of_addr_rawptr,
}
locate_edge_page_table_entry_of_addr_u64 :: proc(addr: u64)-> (entry: PageEntryPtr) {
    return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_int :: proc(addr: int)-> (entry: PageEntryPtr) {
    return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_uint :: proc(addr: uint)-> (entry: PageEntryPtr) {
    return locate_edge_page_table_entry_of_addr_uintptr(uintptr(addr))
}
locate_edge_page_table_entry_of_addr_uintptr :: proc(addr: uintptr)-> (entry: PageEntryPtr) {
    return locate_edge_page_table_entry_of_addr_rawptr(rawptr(addr))
}
locate_edge_page_table_entry_of_addr_rawptr :: proc(addr: rawptr) -> (entry: PageEntryPtr) {
    AddressBreakdown :: bit_field u64 {
        offset: u64 | 12,
        level1: u64 | 9,
        level2: u64 | 9,
        level3: u64 | 9,
        level4: u64 | 9,
        // could be used for address sizes > 48 bits, but we don't support that.
        // Please don't run a hobbyist OS on your supercomputer with a terabyte of ram.
        signx: u16 | 16,
    }
    address := transmute(AddressBreakdown) addr
    level_4 : ^PageMapLevel4 = get_page_table_base()
    level_4_entry := &level_4.entries[address.level4]
    if(!level_4_entry.present) {
        return level_4_entry
    }
    level_3 := transmute(^PageMapLevel3)(level_4_entry.next_level_div_4K << 12)
    level_3_entry := &level_3.entries[address.level3]
    if(level_3_entry.large.size || !level_3_entry.small.present) {
        return level_3_entry
    }
    //present but not big
    level_2 := transmute(^PageMapLevel2)(level_3_entry.small.next_level_div_4K << 12)
    level_2_entry := &level_2.entries[address.level2]
    if(level_2_entry.large.size || !level_2_entry.small.present) {
        return level_2_entry
    }
    level_1 := transmute(^PageMapLevel1)(level_2_entry.small.next_level_div_4K << 12)
    return &level_1.entries[address.level1]
}