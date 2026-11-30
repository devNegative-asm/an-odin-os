package kernel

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

kprint_i :: proc "contextless" (i: int) {
    uval := uint(i)
    if i < 0 {
        serial_write_byte('-')
        uval = 0 - uval
    }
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

kprint_s :: proc {
    kprint_bytes,
    kprint_string
}
kprint_bytes :: proc "contextless" (s: []u8) {
    for c in s {
        serial_write_byte(c)
    }
}
kprint_string :: proc "contextless" (s: string) {
    kprint_bytes(transmute([]u8)s)
}

kprint :: proc "contextless" (args: ..union{int, string, []u8}) {
    for arg, ind in args {
        switch val in arg {
            case int:
                kprint_i(val)
            case string:
                kprint_s(val)
            case []u8:
                kprint_s(val)
            case:
                kprint_string("<unhandled typeid>")
        }
    }
}
// we start with the first 256MiB identity mapped via 128 x 2Mib large pages
// our stack can start at the end of that. 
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

    for {
        pause()
    }
}
