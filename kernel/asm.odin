package kernel
out_byte :: asm(port: u16, val: u8) [#volatile, #clobber memory, port = %dx, val = %al] {
    out
}
out_word :: asm(port: u16, val: u16) [#volatile, #clobber memory, port = %dx, val = %ax] {
    out
}
out_dword :: asm(port: u16, val: u32) [#volatile, #clobber memory, port = %dx, val = %eax] {
    out
}
in_byte :: asm(port: u16) -> (val: u8) [#volatile, #clobber memory, port = %dx, val = %al] {
    in
}
in_word :: asm(port: u16) -> (val: u16) [#volatile, #clobber memory, port = %dx, val = %ax] {
    in
}
in_dword :: asm(port: u16) -> (val: u32) [#volatile, #clobber memory, port = %dx, val = %eax] {
    in
}
hlt :: asm() -> ! [#volatile, #clobber memory] {
    hlt
}
pause :: asm() [#volatile] {
    pause
}

IDT_DESCRIPTOR :: struct #packed {
    size: u16, // One less than the size of the IDT in bytes
    offset: rawptr,
}
INTERRUPT_DESCRIPTOR :: struct #align(16) {
    offset_low: u16,
    code_segment_selector: u16,
    packed: bit_field u16 {
        interrupt_stack_table: int | 3,
        _reserved: int | 5,
        gate_type: int | 4,
        _reserved1: int | 1,
        interrupt_privelege: int | 2,
        present: bool | 1,
    },
    offset_mid: u16,
    offset_high: u32,
    reserved: u32
}
#assert(size_of(INTERRUPT_DESCRIPTOR) == 16)
CODE_SEGMENT_SELECTOR :: 0x18
INTERRUPT_DESCRIPTOR_TABLE :: struct #align(4096) {
    table: [256]INTERRUPT_DESCRIPTOR
}
