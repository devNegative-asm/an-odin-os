package user

import "core:slice"
import "base:intrinsics"

@(export, link_name="_start")
main :: proc "contextless" (syscommands: ^SysCommandPage) {
	hexit := "0123456789ABCDEF"
	slice.zero(us_text[:])
	slice.zero(sector[:])
	syscommands.commands[0].data1 = 0
	syscommands.commands[0].data2 = u64(uintptr(&sector))
	syscommands.commands[0].data3 = u64(len(sector))
	intrinsics.atomic_store_explicit(&syscommands.commands[0].header, {
		opcode = .READ_SECTOR,
		complete = false,
		pending = true,
	}, .Release)
	syscommands.commands[1].data1 = u64(transmute(u32)Color{r = 255, g = 255})
	syscommands.commands[1].data2 = transmute(u64)RectBoundsX{50, 60}
	syscommands.commands[1].data3 = transmute(u64)RectBoundsY{50, 600}
	intrinsics.atomic_store_explicit(&syscommands.commands[1].header, {
		opcode = .DRAW_RECT,
		complete = false,
		pending = true,
	}, .Release)
	syscall_exec()
	for i, ind in sector {
		us_text[ind*2] = hexit[(i&0xf0)>>4]
		us_text[ind*2 + 1] = hexit[(i&0x0f)]
	}
	us_text[1024] = '\n'

	syscommands.commands[0].data1 = transmute(u64)raw_data(us_text[:])
	syscommands.commands[0].data2 = u64(len(us_text))
	intrinsics.atomic_store_explicit(&syscommands.commands[0].header, {
		opcode = .PRINT_STRING,
		complete = false,
		pending = true,
	}, .Release)
	syscall_exec()
	usermode_test_string := "hi from drive"
	for {
		syscommands.commands[0].data1 = transmute(u64)raw_data(usermode_test_string)
		syscommands.commands[0].data2 = transmute(u64)len(usermode_test_string)
		intrinsics.atomic_store_explicit(&syscommands.commands[0].header, {
			opcode = .PRINT_STRING,
			complete = false,
			pending = true,
		}, .Release)
		now := rdtsc()
		syscall_exec()
		for rdtsc() < now + 15_000_000_000 {// approx 5 seconds
			pause()
		}
	}

	bad_addr := cast(^u8)uintptr(u16(sector[510]) << 8 | u16(sector[511]))
	bad_addr^ = 1
	return
}
