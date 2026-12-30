package kernel
import "core:fmt"

screenlog_globals: struct {
	row, col: int,
	lock: Spinlock,
	buffer: [4096]u8
}

SCREENLOG_CHAR_WIDTH :: 8
SCREENLOG_CHAR_HEIGHT :: 8
SCREENLOG_CHAR_SCALE :: 2

screenlogf :: proc(format: string, args: ..any) {
	spin_lock_guard(&screenlog_globals.lock)
	s := fmt.bprintf(screenlog_globals.buffer[:], format, ..args)
	for char in s {
		if char == '\n' {
			screenlog_globals.row += 1
			screenlog_globals.col = 0
			if (screenlog_globals.row + 1) * (SCREENLOG_CHAR_HEIGHT * SCREENLOG_CHAR_SCALE) >= int(vbe_mode_info.y_resolution) {
				screenlog_globals.row = 0
			}
		} else {
			bitmap := char < len(char_bitmaps) ? char_bitmaps[char] : 0
			for pix in u64(0)..<64 {
				color := (bitmap >> pix) & 1 == 1
				for i in 0..<SCREENLOG_CHAR_SCALE do for j in 0..<SCREENLOG_CHAR_SCALE {
					draw_row := screenlog_globals.row * (SCREENLOG_CHAR_HEIGHT * SCREENLOG_CHAR_SCALE) + (SCREENLOG_CHAR_HEIGHT - 1 - int(pix / SCREENLOG_CHAR_WIDTH)) * SCREENLOG_CHAR_SCALE + i
					draw_col := screenlog_globals.col * (SCREENLOG_CHAR_WIDTH * SCREENLOG_CHAR_SCALE) + (SCREENLOG_CHAR_WIDTH - 1 - int(pix % SCREENLOG_CHAR_WIDTH)) * SCREENLOG_CHAR_SCALE + j
					draw_color := color ? Color{} : Color{r = 255, g = 255, b = 255}
					draw_pointer :=
						uintptr(vbe_mode_info.phys_base_pointer) +
						uintptr(draw_col) * uintptr(vbe_mode_info.bits_per_pixel >> 3) +
						uintptr(draw_row) * uintptr(vbe_mode_info.bytes_per_scanline)
					if vbe_mode_info.bits_per_pixel == 32 {
						color := format_color(draw_color, u32)
						(cast(^u32)draw_pointer)^ = color
					} else if vbe_mode_info.bits_per_pixel == 16 {
						color := format_color(draw_color, u16)
						(cast(^u16)draw_pointer)^ = color
					} else if vbe_mode_info.bits_per_pixel == 24 {
						color := format_color(draw_color, u32)
						u24 :: struct { l,m,h: u8 }
						(cast(^u24)draw_pointer)^ = (cast(^u24)&color)^
					}
				}
			}
			screenlog_globals.col += 1
			if (screenlog_globals.col + 1) * (SCREENLOG_CHAR_WIDTH * SCREENLOG_CHAR_SCALE) >= int(vbe_mode_info.x_resolution) {
				screenlog_globals.col = 0
				screenlog_globals.row += 1
				if (screenlog_globals.row + 1) * (SCREENLOG_CHAR_HEIGHT * SCREENLOG_CHAR_SCALE) >= int(vbe_mode_info.y_resolution) {
					screenlog_globals.row = 0
				}
			}
		}
	}
}


// 8x8 bitmaps for printable ASCII (0x20–0x7E).
// Each u64 encodes an 8x8 glyph. Bit layout: bit = row*8 + col,
// where row 0 is the bottom row and col 0 is the rightmost column.
// So bit 0 = bottom-right, bit 63 = top-left.
char_bitmaps := [?]u64 {
    32 = 0x0000000000000000, // space
    33 = 0x1818181800181800, // !
    34 = 0x6C6C240000000000, // "
    35 = 0x6C6CFE6CFE6C6C00, // #
    36 = 0x183E603C067C1800, // $
    37 = 0x0066ACD818326600, // %
    38 = 0x386C3876DCCCCC76, // &
    39 = 0x1818300000000000, // '
    40 = 0x0C18303030180C00, // (
    41 = 0x30180C0C0C183000, // )
    42 = 0x00663CFF3C660000, // *
    43 = 0x0018187E18180000, // +
    44 = 0x0000000000181830, // ,
    45 = 0x0000007E00000000, // -
    46 = 0x0000000000181800, // .
    47 = 0x060C183060C08000, // /
    0x30 = 0x3C666E7E76663C00, // 0
    0x31 = 0x1838181818187E00, // 1
    0x32 = 0x3C66060C18307E00, // 2
    0x33 = 0x3C66061C06663C00, // 3
    0x34 = 0x0C1C3C6CCCFE0C00, // 4
    0x35 = 0x7E607C0606663C00, // 5
    0x36 = 0x1C30607C66663C00, // 6
    0x37 = 0x7E66060C18181800, // 7
    0x38 = 0x3C66663C66663C00, // 8
    0x39 = 0x3C66663E060C3800, // 9
    0x3a = 0x0018180000181800, // :
    0x3b = 0x0018180000181830, // ;
    0x3c = 0x0C18306030180C00, // <
    0x3d = 0x00007E007E000000, // =
    0x3e = 0x30180C060C183000, // >
    0x3f = 0x3C66060C18001800, // ?
    0x40 = 0x3C666E6E60603C00, // @
    0x41 = 0x183C66667E666600, // A
    0x42 = 0x7C66667C66667C00, // B
    0x43 = 0x3C66606060663C00, // C
    0x44 = 0x786C6666666C7800, // D
    0x45 = 0x7E60607C60607E00, // E
    0x46 = 0x7E60607C60606000, // F
    0x47 = 0x3C66606E66663C00, // G
    0x48 = 0x6666667E66666600, // H
    0x49 = 0x3C18181818183C00, // I
    0x4a = 0x1E0C0C0C0C6C3800, // J
    0x4b = 0x666C7870786C6600, // K
    0x4c = 0x6060606060607E00, // L
    0x4d = 0x63777F6B63636300, // M
    0x4e = 0x66767E7E6E666600, // N
    0x4f = 0x3C66666666663C00, // O
    0x50 = 0x7C66667C60606000, // P
    0x51 = 0x3C6666666E3C0E00, // Q
    0x52 = 0x7C66667C786C6600, // R
    0x53 = 0x3C66603C06663C00, // S
    0x54 = 0x7E5A181818183C00, // T
    0x55 = 0x6666666666663C00, // U
    0x56 = 0x66666666663C1800, // V
    0x57 = 0x6363636B7F776300, // W
    0x58 = 0x66663C183C666600, // X
    0x59 = 0x6666663C18183C00, // Y
    0x5a = 0x7E060C1830607E00, // Z
    0x5b = 0x3C30303030303C00, // [
    0x5c = 0xC06030180C060200, // backslash
    0x5d = 0x3C0C0C0C0C0C3C00, // ]
    0x5e = 0x183C660000000000, // ^
    0x5f = 0x00000000000000FF, // _
    0x60 = 0x30180C0000000000, // `
    0x61 = 0x00003C063E663E00, // a
    0x62 = 0x60607C6666667C00, // b
    0x63 = 0x00003C6660663C00, // c
    0x64 = 0x06063E6666663E00, // d
    0x65 = 0x00003C667E603C00, // e
    0x66 = 0x1C30307C30303000, // f
    0x67 = 0x00003E66663E067C, // g
    0x68 = 0x60607C6666666600, // h
    0x69 = 0x1800381818183C00, // i
    0x6a = 0x0C000C0C0C0C6C38, // j
    0x6b = 0x6060666C786C6600, // k
    0x6c = 0x3818181818183C00, // l
    0x6d = 0x0000777F6B6B6300, // m
    0x6e = 0x00007C6666666600, // n
    0x6f = 0x00003C6666663C00, // o
    0x70 = 0x00007C66667C6060, // p
    0x71 = 0x00003E66663E0606, // q
    0x72 = 0x00006C7660606000, // r
    0x73 = 0x00003E603C067C00, // s
    0x74 = 0x30307C3030301C00, // t
    0x75 = 0x0000666666663E00, // u
    0x76 = 0x00006666663C1800, // v
    0x77 = 0x0000636B6B7F3600, // w
    0x78 = 0x0000663C183C6600, // x
    0x79 = 0x00006666663E067C, // y
    0x7a = 0x00007E0C18307E00, // z
    0x7b = 0x0E18187018180E00, // {
    0x7c = 0x1818181818181800, // |
    0x7d = 0x7018180E18187000, // }
    0x7e = 0x000076DC00000000, // ~
}