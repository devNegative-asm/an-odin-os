package kernel

import "base:runtime"
import "base:intrinsics"

IDT: INTERRUPT_DESCRIPTOR_TABLE
IDT_DESC: IDT_DESCRIPTOR
timer_ticks: u64

interrupt_stack_bottom: uintptr
interrupt_stack_top: uintptr

IDT_DESCRIPTOR :: struct #packed {
    size: u16, // One less than the size of the IDT in bytes
    offset: rawptr,
}
TSS64 :: struct #packed {
    reserved0: u32,
    rsp: [3]u64,
    reserved1: u64,
    ist: [7]u64,
    reserved2: u32,
    reserved3: u32,
    io_map_base: u16,
    reserved4: u16,
}
SEGMENT_DESCRIPTOR :: struct #packed {
    limit_low: u16,
    base_low: u16,
    base_middle: u8,
    access: u8,
    limit_flags: u8,
    base_high: u8,
}
TSS_DESCRIPTOR :: struct #packed {
    segment: SEGMENT_DESCRIPTOR,
    base_upper: u32,
    reserved: u32,
}
GDT :: struct #packed {
    null: SEGMENT_DESCRIPTOR,
    code32: SEGMENT_DESCRIPTOR,
    data32: SEGMENT_DESCRIPTOR,
    code64: SEGMENT_DESCRIPTOR,
    tss: TSS_DESCRIPTOR,
}
TSS_SELECTOR :: 0x20
INTERRUPT_STACK_SIZE :: 16 * 1024
#assert(INTERRUPT_STACK_SIZE >= 40 + 15*8 + 512 + 256 + 1024)
#assert(size_of(SEGMENT_DESCRIPTOR) == 8)
#assert(size_of(TSS_DESCRIPTOR) == 16)
#assert(size_of(GDT) == 48)
#assert(TSS_SELECTOR == 4 * size_of(SEGMENT_DESCRIPTOR))
INTERRUPT_DESCRIPTOR :: struct #align(16) {
    offset_low: u16,
    code_segment_selector: u16,
    packed: bit_field u16 {
        interrupt_stack_table: int | 3,
        _reserved: int | 5,
        gate_type: u8 | 4,
        _reserved1: int | 1,
        interrupt_privelege: int | 2,
        present: bool | 1,
    },
    offset_mid: u16,
    offset_high: u32,
    reserved: u32
}
#assert(size_of(INTERRUPT_DESCRIPTOR) == 16)
#assert(size_of(TSS64) == 104)
CODE_SEGMENT_SELECTOR :: 0x18
TIMER_VECTOR :: 0x20
PS2_KEYBOARD_VECTOR :: 0x21

TRAP_VECTOR :: 3
UD_TRAP_VECTOR :: 6
PF_VECTOR :: 14
GP_VECTOR :: 13
INTERRUPT_DESCRIPTOR_TABLE :: struct #align(4096) {
    table: [256]INTERRUPT_DESCRIPTOR
}
#assert(size_of(INTERRUPT_DESCRIPTOR_TABLE) == 4096)


set_interrupt_gate :: proc "contextless" (vector: int, handler: proc "naked" () -> !, ist_index: u8) {
    address := transmute(u64)handler
    entry := &IDT.table[vector]
    entry.offset_low = u16(address)
    entry.code_segment_selector = CODE_SEGMENT_SELECTOR
    entry.packed.interrupt_stack_table = int(ist_index)
    entry.packed._reserved = 0
    entry.packed.gate_type = 0xE
    entry.packed._reserved1 = 0
    entry.packed.interrupt_privelege = 0
    entry.packed.present = true
    entry.offset_mid = u16(address >> 16)
    entry.offset_high = u32(address >> 32)
    entry.reserved = 0
}

init_interrupts :: proc "contextless" () {
    disable_interrupts()

    // Keep descriptor and stack storage inside the kernel-owned heap.
    tss_memory, tss_ok := heap_reserve_static(size_of(TSS64), 16)
    gdt_memory, gdt_ok := heap_reserve_static(size_of(GDT), 16)
    privilege_stack_memory, privilege_stack_ok := heap_reserve_static(INTERRUPT_STACK_SIZE, 16)
    interrupt_stack_memory, interrupt_stack_ok := heap_reserve_static(INTERRUPT_STACK_SIZE, 16)
    pf_stack_memory, pf_stack_ok := heap_reserve_static(INTERRUPT_STACK_SIZE, 16)
    if !tss_ok || !gdt_ok || !privilege_stack_ok || !interrupt_stack_ok {
        unexpected_interrupt_entry()
    }
    tss := cast(^TSS64)tss_memory
    tss.reserved0 = 0
    for i in 0..<len(tss.rsp) {
        tss.rsp[i] = 0
    }
    tss.reserved1 = 0
    for i in 0..<len(tss.ist) {
        tss.ist[i] = 0
    }
    tss.reserved2 = 0
    tss.reserved3 = 0
    tss.reserved4 = 0
    privilege_stack_top := transmute(uintptr)privilege_stack_memory + INTERRUPT_STACK_SIZE
    interrupt_stack_bottom = transmute(uintptr)interrupt_stack_memory
    interrupt_stack_top = interrupt_stack_bottom + INTERRUPT_STACK_SIZE
    tss.rsp[0] = u64(privilege_stack_top)
    tss.ist[0] = u64(interrupt_stack_top)
    tss.io_map_base = size_of(TSS64)

    // Preserve the boot GDT selectors and install a TSS descriptor whose base
    // is the heap reservation. Entries 4 and 5 form the 16-byte TSS descriptor.
    gdt := cast(^GDT)gdt_memory
    gdt.null = SEGMENT_DESCRIPTOR{}
    gdt.code32 = SEGMENT_DESCRIPTOR{
        limit_low = 0xFFFF,
        access = 0x9A,
        limit_flags = 0xCF,
    }
    gdt.data32 = SEGMENT_DESCRIPTOR{
        limit_low = 0xFFFF,
        access = 0x92,
        limit_flags = 0xCF,
    }
    gdt.code64 = SEGMENT_DESCRIPTOR{
        limit_low = 0xFFFF,
        access = 0x9A,
        limit_flags = 0xAF,
    }
    tss_base := transmute(u64)tss_memory
    gdt.tss.segment = SEGMENT_DESCRIPTOR{
        limit_low = 0x67,
        base_low = u16(tss_base),
        base_middle = u8(tss_base >> 16),
        access = 0x89,
        base_high = u8(tss_base >> 24),
    }
    gdt.tss.base_upper = u32(tss_base >> 32)
    gdt.tss.reserved = 0
    gdt_desc := IDT_DESCRIPTOR{size = u16(size_of(GDT) - 1), offset = gdt_memory}
    load_gdt(&gdt_desc)
    load_task_register()

    for vector in 0..<256 {
        set_interrupt_gate(vector, unexpected_interrupt_entry, 0)
    }
    set_interrupt_gate(TIMER_VECTOR, timer_interrupt_entry, 0)
    set_interrupt_gate(TRAP_VECTOR, trap_interrupt_entry, 0)
    set_interrupt_gate(UD_TRAP_VECTOR, ud_trap_interrupt_entry, 0)
    set_interrupt_gate(PF_VECTOR, page_fault_interrupt_entry, 0)
    set_interrupt_gate(PS2_KEYBOARD_VECTOR, keyboard_interrupt_entry, 0)

    IDT_DESC.size = u16(size_of(IDT) - 1)
    IDT_DESC.offset = rawptr(&IDT)
    load_idt(&IDT_DESC)

    // Remap the 8259 PIC to vectors 32..47; mask all but IRQ0.
    out_byte(0x20, 0x11)
    out_byte(0xA0, 0x11)
    out_byte(0x21, 0x20)
    out_byte(0xA1, 0x28)
    out_byte(0x21, 0x04)
    out_byte(0xA1, 0x02)
    out_byte(0x21, 0x01)
    out_byte(0xA1, 0x01)
    out_byte(0x21, 0xFC)
    out_byte(0xA1, 0xFF)
    out_byte(0x43, 0x36)
    irq_clock_speed_hz := 1193182
    irq_desired_freq_hz := 100
    irq_req := u16((irq_clock_speed_hz + irq_desired_freq_hz / 2) / irq_desired_freq_hz)
    if irq_req == 0 do irq_req = u16((irq_clock_speed_hz + 50)/ 100) // default to ~100hz
    if irq_req == 0 do irq_req = 11932 // if we really fucked up, just set it to something.

    out_byte(0x40, u8(irq_req & 0xFF))
    out_byte(0x40, u8(irq_req >> 8))
    enable_interrupts()
}

timer_interrupt_body :: proc "contextless" () {
    intrinsics.atomic_add(&timer_ticks, 1)
    handle_mouse_kb_io()
    out_byte(0x20, 0x20)
}

interrupt_stack_has_room :: proc "contextless" () -> bool {
    marker: u8
    current := transmute(uintptr)&marker
    if current < interrupt_stack_bottom || current > interrupt_stack_top {
        return false
    }
    // The entry save and this check's call frame are already on the stack.
    // Allow up to 256 bytes for this check's own frame and keep another 1 KiB
    // available before entering the handler body.
    return current - interrupt_stack_bottom >= 256 + 1024
}

timer_interrupt_entry :: proc "naked" () -> ! {
    interrupt_save_everything()
    timer_interrupt_body()
    interrupt_restore_everything()
    iretq()
}

trap_interrupt_body :: proc "contextless" (rip: rawptr) -> ! {
    kprint("Executed unexpected trap instruction at ", rip, "\n")
    hcf()
}

keyboard_interrupt_entry :: proc "naked" () -> ! {
    interrupt_save_everything()
    handle_mouse_kb_io()
    out_byte(0x20, 0x20)
    interrupt_restore_everything()
    iretq()
}

trap_interrupt_entry:: proc "naked" () -> ! {
    interrupt_save_everything()
    get_rip :: asm () -> (rip: rawptr) [] {
        mov rip, [%rsp + 120]
    }
    trap_interrupt_body(get_rip())
    // interrupt_restore_everything()
}

ud_trap_interrupt_body :: proc "contextless" (rip: rawptr) -> ! {
    kprint("Executed invalid opcode at ", rip, "\n")
    hcf()
}

ud_trap_interrupt_entry :: proc "naked" () -> ! {
    interrupt_save_everything()
    get_rip :: asm () -> (rip: rawptr) [] {
        mov rip, [%rsp + 120]
    }
    ud_trap_interrupt_body(get_rip())
    // interrupt_restore_everything()
}

page_fault_interrupt_body :: proc "contextless" (error_code: u64, fault_virtual_address: rawptr) {
    kprint("page fault detected at ", fault_virtual_address, " error code ", error_code, "\n")

    // page_as_it_is := locate_edge_page_table_entry_of_addr(addr)
    // kprint(fmt.bprintfln(temp_buffer, "%v", page_as_it_is))
}

page_fault_interrupt_entry :: proc "naked" () -> ! {
    (asm ()  [#volatile, #preserve %rax]{
        #byte 0x50 // push %rax
        mov %rax, %cr2
    })()
    interrupt_save_everything()
    error_code, fault_virtual_address := (asm () -> (error_code: u64, fault_virtual_address: rawptr) [#volatile, #preserve %rax]{
        mov error_code, [%rsp + 128]
        mov fault_virtual_address, %rax
    })()
    page_fault_interrupt_body(error_code, fault_virtual_address)
    interrupt_restore_everything()
    (asm ()  [#volatile, #preserve %rax]{
        #byte 0x58 // pop %rax
        #byte 0x48 // add %rsp, 8
        #byte 0x83
        #byte 0xc4
        #byte 0x08
    })()
    iretq()
}

debug_proc_hcf :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
    kprint(prefix, " ", message, " in ", loc.procedure, " @ ", loc.file_path, ":", loc.line, ":", loc.column, "\n")
    hcf()
}