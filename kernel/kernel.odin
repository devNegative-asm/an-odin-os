package kernel

import "base:runtime"
import "base:intrinsics"
import "core:fmt"

BIOS_COLOR :: bit_field u8 {
    foreground: u8 | 4,
    background: u8 | 4,
}
BIOS_COLOR_WHITE :: BIOS_COLOR{foreground = 15}
BIOS_CHAR :: struct {
    char: u8,
    color: BIOS_COLOR,
}
BIOS_PIXELS : ^[2000]BIOS_CHAR = auto_cast uintptr(0xB8000)

RealmodeFarPointer :: struct {
    offset: u16,
    segment: u16,
}

far_pointer_to_ptr :: proc(farptr: RealmodeFarPointer) -> rawptr {
    return rawptr(uintptr(farptr.offset) + uintptr(farptr.segment) * 16)
}

VBE_CONTROLLER_INFO :: struct #packed {
    signature: [4]u8,
    version: u16,
    oem_string_ptr: RealmodeFarPointer,
    capabilitiews: [4]u8,
    video_mode_ptr: RealmodeFarPointer,
    total_memory: u16,
    oem_software_rev: u16,
    oem_vendor_name_ptr,
    oem_product_name_ptr,
    oem_product_rev_ptr: RealmodeFarPointer,
    reserved: [222]u8,
    oem_data: [256]u8,
}
#assert(size_of(VBE_CONTROLLER_INFO) == 512)

VBE_MODE_INFO_BLOCK :: struct #packed {
    mode_attributes: u16,
    win_a_attributes: u8,
    win_b_attributes: u8,
    win_granularity: u16,
    win_size: u16,
    win_a_segment: u16,
    win_b_segment: u16,
    win_func_ptr: u32,
    bytes_per_scanline: u16,
    x_resolution: u16,
    y_resolution: u16,
    x_char_size, y_char_size: u8,
    number_of_planes: u8,
    bits_per_pixel: u8,
    number_of_banks: u8,
    memory_model: u8,
    bank_size: u8,
    number_of_image_pages: u8,
    reserved: u8,
    direct_color_red_mask_size: u8,
    direct_color_red_field_pos: u8,
    direct_color_green_mask_size: u8,
    direct_color_green_field_pos: u8,
    direct_color_blue_mask_size: u8,
    direct_color_blue_field_pos: u8,
    reserved_mask_size: u8,
    reserved_field_pos: u8,
    direct_color_mode_info: u8,
    phys_base_pointer: u32,
    off_screen_mem_offset: u32,
    off_screen_mem_size: u16,
    reserved_remainder: [206]u8,
}
#assert(size_of(VBE_MODE_INFO_BLOCK) == 256)


AddressRangeType :: enum u32 {
    MEMORY = 1,
    RESERVED,
    ACPI_RECLAIM,
    NVS,
    UNUSABLE,
    DISABLED,
    PERSISTENT,
    // OEM_DEFINED = 12,
}
AddressRangeTypeString: [AddressRangeType]string = {
    .MEMORY = "MEMORY",
    .RESERVED = "RESERVED",
    .ACPI_RECLAIM = "ACPI_RECLAIM",
    .NVS = "NVS",
    .UNUSABLE = "UNUSABLE",
    .DISABLED = "DISABLED",
    .PERSISTENT = "PERSISTENT",
}

AddressRange :: struct #packed {
    recordSize: u64,
    addr: rawptr,
    length: u64,
    type: AddressRangeType,
    extended_attributes: bit_field u32 {
        reserved_one: u8 | 1,
        reserved_zero: u8 | 2,
        addr_range_error_log: bool | 1,
        _reserved: u32 | 28
    }
}

// these are assigned by the bootloader. Trust the process.
vbe_ptr: ^VBE_CONTROLLER_INFO = auto_cast uintptr(0x500)
vbe_mode_info: ^VBE_MODE_INFO_BLOCK = auto_cast uintptr(0x700)
address_range_table: ^[1024]AddressRange = auto_cast uintptr(0x7E00)

COM1_PORT :: 0x3f8

init_serial :: proc "contextless" () -> (success: bool) {
    out_byte(COM1_PORT + 1, 0x00)
    out_byte(COM1_PORT + 3, 0x80)
    out_byte(COM1_PORT + 0, 0x03)
    out_byte(COM1_PORT + 1, 0x00)
    out_byte(COM1_PORT + 3, 0x03)
    out_byte(COM1_PORT + 2, 0xC7)
    out_byte(COM1_PORT + 4, 0x0B)
    out_byte(COM1_PORT + 4, 0x1E)
    out_byte(COM1_PORT + 0, 0xAE)
    for i := 0; i < 10000; i += 1 {
        if (in_byte(COM1_PORT + 5) & 1) != 0 {
            if in_byte(COM1_PORT + 0) != 0xAE {
                out_byte(COM1_PORT + 4, 0x00)
                return false
            }
            out_byte(COM1_PORT + 4, 0x0F)
            return true
        }
        pause()
    }
    // Timeout: disable UART interrupts and leave loopback mode.
    out_byte(COM1_PORT + 4, 0x00)
    return false
}

serial_read_byte :: proc "contextless" () -> (value: u8, success: bool) {
    if (in_byte(COM1_PORT + 5) & 0x01) == 0 {
        return 0, false
    }
    return in_byte(COM1_PORT + 0), true
}

serial_write_byte :: proc "contextless" (value: u8) -> (success: bool) {
    if (in_byte(COM1_PORT + 5) & 0x20) == 0 {
        return false
    }
    out_byte(COM1_PORT + 0, value)
    return true
}

kprint_u :: proc "contextless" (uval: uint) {
    uval := uval
    buf: [24]u8
    ind := 23
    buf[ind] = '0'
    for ind > 0 {
        a := uval / 10
        b := u8(uval % 10)
        buf[ind] = '0' + b
        uval = a
        if uval == 0 {
            break
        }
        ind -= 1
    }
    
    kprint_s(buf[ind:])
}

kprint_i :: proc "contextless" (i: int) {
    uval := uint(i)
    if i < 0 {
        serial_write_byte('-')
        uval = 0 - uval
    }
    kprint_u(uval)
}
kprint_s :: proc {
    kprint_bytes,
    kprint_string
}
kprint_cstring :: proc "contextless" (s: cstring) {
    ptr := cast([^]u8)s
    for ptr[0] != 0 {
        serial_write_byte(ptr[0])
        ptr = ptr[1:]
    }
}
kprint_bytes :: proc "contextless" (s: []u8) {
    for c in s {
        serial_write_byte(c)
    }
}
kprint_string :: proc "contextless" (s: string) {
    kprint_bytes(transmute([]u8)s)
}
kprint_bool :: proc "contextless" (s: bool) {
    if(s) {
        kprint_s("true")
    } else {
        kprint_s("false")
    }
}
kprint_addr :: proc "contextless" (s: rawptr) {
    val:u64 = u64(uintptr(s))
    kprint_s("0x")
    for shift :uint= 60; shift < 64; shift -= 4 {
        nibble := u8((val >> shift) & 0x0f)
        if nibble < 10 {
            serial_write_byte('0' + nibble)
        } else {
            serial_write_byte('A' + nibble - 10)
        }
    }
}

kprint_u8h :: proc "contextless" (val: u8Hex) {
    val:u8 = u8(val)
    kprint_s("0x")
    for shift :uint= 4; shift < 64; shift -= 4 {
        nibble := u8((val >> shift) & 0x0f)
        if nibble < 10 {
            serial_write_byte('0' + nibble)
        } else {
            serial_write_byte('A' + nibble - 10)
        }
    }
}

u8Hex :: distinct u8
kprint :: proc "contextless" (args: ..union{int, u64, uint, i16, uintptr, string, bool, rawptr, i32, u8, u16, []u8, cstring, u8Hex}) {
    x := [4]u8{}
    g := x[:1]
    g[0] = 34
    for arg, ind in args {
        switch val in arg {
            case cstring:
                kprint_cstring(val)
            case uintptr:
                kprint_addr(rawptr(val))
            case rawptr:
                kprint_addr(val)
            case bool:
                kprint_bool(val)
            case uint:
                kprint_u(val)
            case u16:
                kprint_u(uint(val))
            case u8:
                kprint_u(uint(val))
            case u64:
                kprint_u(uint(val))
            case int:
                kprint_i(val)
            case i32:
                kprint_i(int(val))
            case i16:
                kprint_i(int(val))
            case string:
                kprint_s(val)
            case []u8:
                kprint_s(val)
            case u8Hex:
                kprint_u8h(val)
            case:
                kprint_string("<unhandled typeid>")
        }
    }
}
// we start with the first 256MiB identity mapped via 128 x 2Mib large pages
// our stack can start at the end of that.

// NOLOAD memory: the linker reserves this range after BSS without writing its
// zero-filled contents into the boot image. Static reservations initialize
// their own objects; stack bytes are written before they are read.
@(link_section = ".kheap")
kheap: [134217728]u8

kernel_heap_metadata : struct {
    //offset into the kheap after which ordinary allocations can be made
    reserved_static: int,
}

// Reserves an aligned, non-freeing region for kernel structures that need a
// stable address for the lifetime of the kernel.
heap_reserve_static :: proc "contextless" (size, alignment: uintptr) -> (memory: rawptr, success: bool) {
    if size == 0 || alignment == 0 || (alignment & (alignment - 1)) != 0 {
        return nil, false
    }
    used := uintptr(kernel_heap_metadata.reserved_static)
    heap_size := uintptr(len(kheap))
    if used > heap_size {
        return nil, false
    }
    if alignment - 1 > heap_size - used {
        return nil, false
    }
    aligned_offset := (used + alignment - 1) & ~(alignment - 1)
    if size > heap_size || aligned_offset > heap_size - size {
        return nil, false
    }
    end := aligned_offset + size
    kernel_heap_metadata.reserved_static = int(end)
    base := transmute(uintptr)&kheap[0]
    return rawptr(base + aligned_offset), true
}

//todo: finish this allocator
kernel_heap_allocator : runtime.Allocator = {
    data = &kernel_heap_metadata,
    procedure = proc(
        allocator_data: rawptr,
        mode: runtime.Allocator_Mode,
        size: int,
        alignment: int,
        old_memory: rawptr,
        old_size: int,
        locations: runtime.Source_Code_Location) -> ([]u8, runtime.Allocator_Error) {

        metadata := cast(^type_of(kernel_heap_metadata))allocator_data
        switch mode {
            case .Alloc:
            case .Free:
            case .Free_All:
            case .Resize:
            case .Query_Features:
                return nil, .Mode_Not_Implemented
            case .Query_Info:
                return nil, .Mode_Not_Implemented
            case .Alloc_Non_Zeroed:
            case .Resize_Non_Zeroed:
        }
        return nil, .Mode_Not_Implemented
    }
}

serial_logger : runtime.Logger = {
    data = nil,
    lowest_level = .Debug,
    options = {},
    procedure = proc(data: rawptr, level: runtime.Logger_Level, text: string, options: runtime.Logger_Options, location := #caller_location) {
        if .Procedure in options {
            kprint(location.file_path,":",location.line,":",location.column," ")
        }
        kprint(text)
        kprint("\n")
    }
}

kernel_default_context: runtime.Context

@(export, link_name="kmain", link_section=".text.kmain")
main :: proc "contextless" () {
    enabled_sse :: asm() [#volatile, #clobber memory, #clobber %rdx] {
        // We start with 256 Mib mapped. The end of this will be our stack.

        // set bits in CR4 to enable SSE instructions
        mov %rdx, %cr4
        or %rdx, 1536
        mov %cr4, %rdx

    }
    enabled_sse()
    
    context = {}
    context.assertion_failure_proc = debug_proc_hcf
    context.allocator = runtime.panic_allocator()
    context.temp_allocator = runtime.panic_allocator()
    context.logger = serial_logger
    kernel_default_context = context

    disable_interrupts()
    // reading the rtc takes a while because we need to wait ~1s for the update cycle.
    // boot_time := read_rtc()
    
    init_interrupts()
    temporaries_buffer, temporaries_buffer_ok := heap_reserve_static(8192,4096)
    assert(temporaries_buffer_ok)
    temp_buffer := (cast([^]u8)temporaries_buffer)[:8192]

    BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'Y'}
    if init_serial() {
        BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'Y'}
    } else {
        BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'N'}
    }

    serial_write_byte('\n')

    kprint_s("^_^\n")
    kprint(1, " greetings from serial\n")
    kprint_s("^_^\n")

    context.logger.procedure(context.logger.data, .Debug, "test", {.Procedure})
    #assert(offset_of(VBE_CONTROLLER_INFO, video_mode_ptr) == 14)
    for i := 0; address_range_table[i].recordSize > 0; i+=1 {
        kprint("addr: ", address_range_table[i].addr, "\n")
        kprint("type: ", AddressRangeTypeString[address_range_table[i].type], "\n")
        kprint("length: ", address_range_table[i].length, "\n")
        kprint("error log: ", address_range_table[i].extended_attributes.addr_range_error_log, "\n")
    }

    vbe_oem_string_ptr := cast(cstring)far_pointer_to_ptr(vbe_ptr.oem_string_ptr)
    kprint(vbe_oem_string_ptr, "\n", cast(rawptr)vbe_oem_string_ptr, "\n")
    
    video_mode_ptr := cast([^]i16)far_pointer_to_ptr(vbe_ptr.video_mode_ptr)
    for (video_mode_ptr[0] != -1) {
        kprint("mode: ", rawptr(uintptr(video_mode_ptr[0])), " loc @ ", rawptr(video_mode_ptr), "\n")
        video_mode_ptr = video_mode_ptr[1:]
    }

    kprint("selected mode = ", vbe_mode_info.bits_per_pixel, "bpp, ", vbe_mode_info.x_resolution, " x ", vbe_mode_info.y_resolution, " px\n")
    kprint("red field = ", vbe_mode_info.direct_color_red_field_pos, " mask = ", vbe_mode_info.direct_color_red_mask_size, "\n")
    kprint("green field = ", vbe_mode_info.direct_color_green_field_pos, " mask = ", vbe_mode_info.direct_color_green_mask_size, "\n")
    kprint("blue field = ", vbe_mode_info.direct_color_blue_field_pos, " mask = ", vbe_mode_info.direct_color_blue_mask_size, "\n")
    kprint("planes count = ", vbe_mode_info.number_of_planes, "\n")
    kprint("ptr = ", rawptr(uintptr(vbe_mode_info.phys_base_pointer)), "\n")
    graphics_buffer_extent := uintptr(vbe_mode_info.y_resolution) * uintptr(vbe_mode_info.bytes_per_scanline)
    kprint("extent = ", graphics_buffer_extent, "\n")


    cpuid := cpuid_01()
    kprint(fmt.bprintfln(temp_buffer, "%#v", cpuid))    
    write_combining_enabled := false
    // MTTR stuff makes cache configuration simpler, but it's probably too coarse grained to use seriously. It only allows examining individual address bits, and we are limited to some small number of regions.

    // use PAT instead. Luckily the code for PAT is also shorter
    if cpuid.supports_pat {
        // 2*PCD+PWT
        // 4*PAT+2*PCD+PWT
        UNCACHEABLE :: 0
        WRITE_COMBINING :: 1
        WRITE_THROUGH :: 4
        WRITE_PROTECTED :: 5
        WRITE_BACK :: 6
        UNCACHEABLE_MINUS :: 7
        PAT_VAL :: [8] struct {
            type: u8
        }
        pat_msr := transmute(PAT_VAL) read_msr(0x277)
        // make PAT msr entry for just `PAT` bit set write-combining instead of whatever it was.
        pat_msr[4] = {type = WRITE_COMBINING}
        kprint(fmt.bprintfln(temp_buffer, "%v", pat_msr))
        write_msr(0x277, transmute(u64)pat_msr)
        write_combining_enabled = true
    }
    // if I was unable to turn write-combining, we need to disable caching instead.

    // we need to map the graphics buffer before it is usable
    page_index_low := u64(vbe_mode_info.phys_base_pointer) >> 12
    page_index_high := (u64(vbe_mode_info.phys_base_pointer) + u64(graphics_buffer_extent) - 1) >> 12
    for page_index := page_index_low; page_index <= page_index_high; page_index += 1 {
        addr := page_index << 12
        page_table := locate_edge_page_table_entry_of_addr(addr)
        switch p in page_table {
            case ^PageEntryLevel4:
                kprint("L4\n")
            case ^PageEntryLevel3:
                kprint("L3: present? ", p.large.present, " p3 addr = ", p, "\n")
                if p.large.present {
                    if p.large.size {
                        // it's already mapped with a large page.
                        if write_combining_enabled {
                            p.large.pat = true
                            p.large.cache_disable = false
                            p.large.write_through = false
                        } else {
                            p.large.cache_disable = true
                        }
                        flush_tlb(transmute(rawptr)addr)
                    } else {
                        // this case goes against the contract of `locate_edge_page_table_entry_of_addr`.
                        assert(false)
                    }
                } else {
                    // create a page table to put into this L3 entry.
                    page_table, ok := heap_reserve_static(4096, 4096)
                    assert(ok)
                    intrinsics.atomic_store(cast(^u64)p, transmute(u64)PageEntryLevel3{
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
                    })
                    // we need to reprocess this to get down to its layer 2 PT.
                    page_index -= 1
                }
                flush_tlb(transmute(rawptr)addr)
            case ^PageEntryLevel2:
                kprint("L2: present? ", p.large.present, " p2 addr = ", p, "\n")
                if p.large.present {
                    if p.large.size {
                        // it's already mapped with a large page.
                        if write_combining_enabled {
                            p.large.pat = true
                            p.large.cache_disable = false
                            p.large.write_through = false
                        } else {
                            p.large.cache_disable = true
                        }
                        flush_tlb(transmute(rawptr)addr)
                    } else {
                        // this case goes against the contract of `locate_edge_page_table_entry_of_addr`.
                        assert(false)
                    }
                } else {
                    // create a page table to put into this L2 entry.
                    page_table, ok := heap_reserve_static(4096, 4096)
                    assert(ok)
                    intrinsics.atomic_store(cast(^u64)p, transmute(u64)PageEntryLevel2{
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
                    })
                    // we need to reprocess this to get down to its layer 1 PT.
                    page_index -= 1
                }
                flush_tlb(transmute(rawptr)addr)

            case ^PageEntryLevel1:
                if p.present {
                    if write_combining_enabled {
                        p.pat = true
                        p.cache_disable = false
                        p.write_through = false
                    } else {
                        p.cache_disable = true
                    }
                } else {
                    // since this is an identity mapping, we don't allocate the page itself.
                    intrinsics.atomic_store(cast(^u64)p, transmute(u64)PageEntryLevel1{
                        present = true,
                        allow_write = true,
                        allow_user_access = false,
                        write_through = false,
                        cache_disable = false,
                        accessed = false,
                        dirty = false,
                        pat = true,
                        // ???
                        global = false,
                        base_addr_div4K = page_index,
                        execute_disable = true,
                    })
                }
                flush_tlb(transmute(rawptr)addr)
        }
    }

    // if true do hcf()
    // 43151562
    // 31754482
    // 13746386
    // kprint(fmt.bprintfln(temp_buffer, "boot time = %v", boot_time))
    last_reported_tick: u64 = 0

    // wait for the mouse to be set up, then configure the keyboard for scan code set 2. Temporarily disable scancodes so we don't get user input
    for {
        if guard_mouse_kb_io() {
            if (kb_mouse_info.state == .GENERAL_READ || kb_mouse_info.state == .GENERAL_WRITE) && len(kb_mouse_info.command_buffer) == 0 {
                append_fixed_capacity_elems(&kb_mouse_info.command_buffer, 
                    {port = KBM_DATA_PORT, byte = 0xF5, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // disable scanning
                    {port = KBM_DATA_PORT, byte = 0xf0, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // SET scan set
                    {port = KBM_DATA_PORT, byte = 0x02, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // set 2
                    {port = KBM_DATA_PORT, byte = 0xf0, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // GET scan set
                    {port = KBM_DATA_PORT, byte = 0x00, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // (get subcommand)
                )
                break
            }
        }
        // hlt needed here otherwise this will hold the lock for such a high percentage of the time, the handler won't get a chance to progress
        hlt()
    }
    keyboard_scan_code_set := 2
    for i in 0..<250 { // up to ~250ms for the keyboard to set the type and ACK. If we don't get a response, default to set 2.
        if guard_mouse_kb_io() {
            if len(kb_mouse_info.incoming_keyboard_buffer) >= 1 {
                res := u8Hex(kb_mouse_info.incoming_keyboard_buffer[0])
                if res >= 1 && res <= 3 {
                    keyboard_scan_code_set = int(res)
                } else {
                    kprint("kb responded with unrecognized mode number ", res, "\n")
                }
                
                kprint("kb is in mode ", keyboard_scan_code_set, "\n")
                ordered_remove(&kb_mouse_info.incoming_keyboard_buffer, 0)
                break
            }
        }
        hlt()
    }
    // re-enable scanning
    for {
        if guard_mouse_kb_io() {
            append_fixed_capacity_elems(&kb_mouse_info.command_buffer, 
                {port = KBM_DATA_PORT, byte = 0xF4, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // enable scanning
            )
            break
        }
        hlt()
    }

    fill : u8 = 0x88
    cls({r = fill})
    for {
        hlt()
        // input mouse & keyboard handling. Without the lock, we might be racing with the interrupt handler
        if _, swap_success := intrinsics.atomic_compare_exchange_strong(&kb_mouse_info.locked, false, true); swap_success {
            defer intrinsics.atomic_store(&kb_mouse_info.locked, false)
            // just drain the mouse queue. We're not using it yet.
            clear(&kb_mouse_info.incoming_mouse_buffer)
            // print whatever key events
            key_events: [dynamic; KBM_BUFFER_SIZE]KeyInfo = {}
            _ = dangerous_read_next_keys(&key_events)
            for key_event in key_events {
                kprint(fmt.bprintfln(temp_buffer, "%v", key_event))
                if key_event.pressed {
                    if key_event.code == .KEY_UP && key_event.pressed {
                        fill += 0x11
                        
                        time := rdtsc()
                        tick := intrinsics.atomic_load(&timer_ticks)
                        cls({r = fill})
                        time2 := rdtsc()
                        tick2 := intrinsics.atomic_load(&timer_ticks)
                        kprint("time diff: ", time2 - time, "\n")
                        kprint("tick diff: ", tick2 - tick, "\n")
                    } else if key_event.code == .KEY_DOWN {
                        fill -= 0x11
                        cls({r = fill})
                    }
                }
            }
        }
    }
}

cls :: proc "contextless"(color: Color) {
    memfill_u32 :: asm(base: u32, fill: u32, count: u32) [base = %edi, fill = %eax, count = %ecx, #clobber %ecx, #preserve %eax, #clobber %edi, #clobber memory, #clobber %flags] {
        cld
        rep
        stosd
    }
    memfill_u16 :: asm(base: u32, fill: u16, count: u32) [base = %edi, fill = %eax, count = %ecx, #clobber %ecx, #preserve %eax, #clobber %edi, #clobber memory, #clobber %flags] {
        cld
        rep
        stosw
    }
    if vbe_mode_info.bits_per_pixel == 32 {
        // for j in 0..<u32(vbe_mode_info.y_resolution) {
        //     pixel := vbe_mode_info.phys_base_pointer + u32(vbe_mode_info.bytes_per_scanline) * j
        //     memfill_u32(pixel, color, u32(vbe_mode_info.x_resolution))
        // }
    } else if vbe_mode_info.bits_per_pixel == 16 {

        color := format_color(color, u16)
        for j in 0..<u32(vbe_mode_info.y_resolution) {
            pixel := vbe_mode_info.phys_base_pointer + u32(vbe_mode_info.bytes_per_scanline) * j
            memfill_u16(pixel, color, u32(vbe_mode_info.x_resolution))
        }
    }
}

Color :: struct {
    b,g,r,a: u8
}
// we could have some weird formats in use
format_color :: proc "contextless" (color: Color, $output_type: typeid) -> output_type {
    red, green, blue: u32
    if vbe_mode_info.direct_color_red_mask_size < 8 {
        red = u32(color.r) >> (8 - vbe_mode_info.direct_color_red_mask_size)
    } else {
        red = u32(color.r) << (vbe_mode_info.direct_color_red_mask_size - 8)
    }
    if vbe_mode_info.direct_color_green_mask_size < 8 {
        green = u32(color.g) >> (8 - vbe_mode_info.direct_color_green_mask_size)
    } else {
        green = u32(color.g) << (vbe_mode_info.direct_color_green_mask_size - 8)
    }
    if vbe_mode_info.direct_color_blue_mask_size < 8 {
        blue = u32(color.b) >> (8 - vbe_mode_info.direct_color_blue_mask_size)
    } else {
        blue = u32(color.b) << (vbe_mode_info.direct_color_blue_mask_size - 8)
    }

    return output_type((red << vbe_mode_info.direct_color_red_field_pos) |
            (green << vbe_mode_info.direct_color_green_field_pos) |
            (blue << vbe_mode_info.direct_color_blue_field_pos))
}