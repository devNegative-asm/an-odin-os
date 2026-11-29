package kernel

BIOS_COLOR :: bit_field u8 {
    foreground: u8 | 4,
    background: u8 | 4,
}
BIOS_COLOR_WHITE :: BIOS_COLOR{foreground = 15}
BIOS_PIXEL :: struct {
    color: BIOS_COLOR,
    char: u8
}

BIOS_PIXELS : ^[2000]BIOS_PIXEL = auto_cast uintptr(0xB8000)

// we start with the first 256MiB identity mapped via 128 x 2Mib large pages
// our stack can start at the end of that. 
@(export, link_name="kmain", link_section=".text.kmain")
main :: proc "naked" () {
    init_sp :: asm() [#volatile, #clobber memory] {
        mov %rsp, 0x10000000 // 256 Mib
    }
    init_sp()
    BIOS_PIXELS[0] = {color = BIOS_COLOR_WHITE, char = 'H'}
    BIOS_PIXELS[1] = {color = BIOS_COLOR_WHITE, char = 'e'}
    BIOS_PIXELS[2] = {color = BIOS_COLOR_WHITE, char = 'l'}
    BIOS_PIXELS[3] = {color = BIOS_COLOR_WHITE, char = 'l'}
    BIOS_PIXELS[4] = {color = BIOS_COLOR_WHITE, char = 'o'}
    hcf :: asm() -> ! [#volatile, #clobber memory] {
        hlt
    }
    for {
        hcf()
    }
}