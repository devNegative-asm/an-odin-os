package kernel

import "core:slice"
import "core:mem"
import "base:intrinsics"
USERMODE_FLAGS :: RFlags{
	.reserved_must_be_1,
	.interrupt,
}

// sysret pseudo-code
//  CS = *(gdt + (IA32_STAR_MSR.high & 0xfffc) + 16)
//  SS = *(gdt + (IA32_STAR_MSR.high & 0xfffc) + 8)
//  rip = rcx
//  rflags = r11
//  permissions = IA32_STAR_MSR.high & 0x03 (copied in (gdt + (IA32_STAR_MSR.high & 0xfffc) + 16)->privelege_level)
sysret_hatch :: asm (usermode_entry: uintptr, usermode_flags: u64, user_stack: uintptr, user_commandpage: uintptr) [#volatile,
	#clobber memory,
	#clobber %flags,
	#clobber %rax,
	#clobber %rbx,
	#clobber %rcx,
	#clobber %rdx,
	#clobber %rsi,
	#clobber %rdi,
	#clobber %rsp,
	#clobber %rbp,
	#clobber %r8,
	#clobber %r9,
	#clobber %r10,
	#clobber %r11,
	#clobber %r12,
	#clobber %r13,
	#clobber %r14,
	#clobber %r15,
	usermode_entry = %rcx,
	usermode_flags = %r11,
	user_stack = %rax,
	user_commandpage = %rdi,
] {
	cli // interrupts that fire while the stack points somewhere else will incorrectly use the kernel stack
	#byte 0x48 // mov rsp,rax
	#byte 0x89
	#byte 0xC4
	#byte 0x48 // sysretq
	#byte 0x0F
	#byte 0x07
}

SysErrorCode :: enum u32 {
	OK,
	LAUNCH_ERROR,
	INVALID_OPCODE,
	UNSUPPORTED,
	INVALID_RANGE,
	MISSING_PERMISSION,
	HW_UNINITIALIZED,
	KERNEL_MISCONFIGURED,
	TIMEOUT,
	EXTERNAL_ERROR,
	RETRY,
}
SysOpcode :: enum u32 {
	PRINT_STRING,
	DRAW_RECT,
	READ_SECTOR,
}
/** Syscall semantics: You get a page of 128 syscall data entries when the process starts. The pointer to this page is put into %rdi.
* on a syscall, we loop over these in order, executing all calls with the pending bit set and complete bit not set.
* The call type depends on the opcode, and the interpretation of data1, data2, and data3 depend on the opcode as well.
* When the call is complete, the complete bit is set and the status is updated. The status code is updated to reflect the error, if there was an error, or 0 if there were none.
* data1, data2, and data3 may hold return values.
* async_pending indicates that a syscall has been accepted and is running in the background. It may be updated later with the result of the operation if the process has not exited by that point.
*/
SysCommand :: struct {
	using header: bit_field u64 {
		opcode: SysOpcode | 24,
		status: SysErrorCode | 16,
		reserved: uint | 4,
		pending: bool | 1,
		async_pending: bool | 1,
		complete: bool | 1,
	},
	data1: u64,
	data2: u64,
	data3: u64,
}
NUM_COMMANDS :: 64
SysCommandPage :: struct #align(4096) {
	commands: [128]SysCommand
}
#assert(size_of(SysCommandPage) == 4096)

RectBoundsX :: struct {x0,x1: i32}
RectBoundsY :: struct {y0,y1: i32}
SyscallEntryType :: enum {SYSCALL, INTERRUPT}

syscall_entry :: proc "naked" () {
	syscall_hatch :: asm () -> (user_stack: uintptr, user_rip: uintptr) [#preserve %rcx, #preserve %rsp, user_rip = %rsi, user_stack = %rbx] {
		// First of all we need a stack, but rcx has our return address.
		mov %rbx, %rsp
		mov %rsi, %rcx
		mov %rdi, [0x27018]
		rdtscp
		// our cpu index is in rcx
		add %rcx, %rcx
		#byte 0x48 // mov %rsp, [%rdi + %rcx*8 + 8]
		#byte 0x8B
		#byte 0x64
		#byte 0xCF
		#byte 0x08
	}
	user_stack, user_rip := syscall_hatch()
	syscall_body(user_stack, user_rip)
	pause()
}

valid_user_address :: proc(#any_int address: i64) -> bool {
	canonical := (address << 16) >> 16
	address_bits := ((1 << 48) - 1) & address
	return address == canonical && address_bits >= (1 << 32)
}
valid_user_slice :: proc {
	valid_user_slice_explicit,
	valid_user_slice_genslice,
}
valid_user_slice_slice :: proc(slc: []u8) -> bool {
	return #force_inline valid_user_slice_explicit(uintptr(raw_data(slc)), len(slc))
}
valid_user_slice_genslice :: proc(slc: $S/[]$T) -> bool {
	new_len, overflowed := intrinsics.overflow_mul(len(slc), size_of(T))
	if overflowed do return false
	return #force_inline valid_user_slice_explicit(uintptr(raw_data(slc)), new_len)
}
valid_user_slice_explicit :: proc(#any_int address: i64, #any_int length: i64) -> bool {
	end_addr, overflowed := intrinsics.overflow_add(u64(address), u64(length - 1))
	return length == 0 || (valid_user_address(address) && length > 0 && length < (1 << 48) && valid_user_address(i64(end_addr)) && !overflowed)
}

syscall_body :: proc "contextless" (user_stack, user_rip: uintptr) {
	my_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	if my_core_info.in_syscall do return
	my_core_info.in_syscall = true
	command_page := cast(^SysCommandPage)my_core_info.current_task.(^UserTask).user_commandpage
	context = kernel_default_context
	for &cmd_write_target in command_page.commands {
		// copy here is mainly because we don't want command to be concurrently modified while we're reading it.
		command := cmd_write_target
		header := command.header
		if header.pending {
			if header.reserved != 0 {
				header.status = .UNSUPPORTED
				header.pending = false
				header.complete = true
				intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
				continue
			}
			success_header := header
			success_header.pending = false
			success_header.complete = true
			success_header.status = .OK
			switch header.opcode {
				case .PRINT_STRING:
					string_data := (transmute([^]u8)command.data1)[:command.data2]
					if valid_user_slice(string_data) {
						// can't be exclusive since a fault could steal execution before the lock is released
						kprint(string_data)
						intrinsics.atomic_store_explicit(&cmd_write_target.header, success_header, .Release)
					} else {
						header.pending = false
						header.complete = true
						header.status = .INVALID_RANGE
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
					}
				case .DRAW_RECT:
					color := transmute(Color)u32(command.data1)
					horiz := transmute(RectBoundsX)command.data2
					vert := transmute(RectBoundsY)command.data3
					vbe_mode := vbe_mode_info^
					y0 := u32(clamp(vert.y0, 0, i32(vbe_mode.y_resolution)))
					y1 := u32(clamp(vert.y1, 0, i32(vbe_mode.y_resolution)))
					x0 := u32(clamp(horiz.x0, 0, i32(vbe_mode.x_resolution)))
					x1 := u32(clamp(horiz.x1, 0, i32(vbe_mode.x_resolution)))
					w := x1 - x0
					if vbe_mode.bits_per_pixel == 32 {
						color := format_color(color, u32)
						for j in y0..<y1 {
							pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j) + uintptr(x0) * 4)
							memfill_u32(pixel, color, u64(w))
						}
					} else if vbe_mode.bits_per_pixel == 24 {
						color := format_color(color, u32)
						u24 :: struct { l,m,h: u8 }
						v: u24 = (cast(^u24)&color)^
						for j in y0..<y1 {
							pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j))
							line := slice.from_ptr(cast(^u24)pixel, int(vbe_mode.x_resolution))
							slice.fill(line[x0:x1], v)
						}
					} else if vbe_mode.bits_per_pixel == 16 {
						color := format_color(color, u16)
						for j in y0..<y1 {
							pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j) + uintptr(x0) * 2)
							memfill_u16(pixel, color, u64(w))
						}
					}
					intrinsics.atomic_store_explicit(&cmd_write_target.header, success_header, .Release)
				case .READ_SECTOR:

					sector := transmute(int)command.data1
					string_data := (transmute([^]u8)command.data2)[:command.data3]
					if valid_user_slice(string_data) {
						// sata writes to physical addresses with DMA. faults won't throw a #PF as we would expect them to. pre-fault the destination
						cmd_write_target.header.pending = false
						intrinsics.atomic_thread_fence(.Release)
						slice.zero(string_data)
						kprintfln_exclusive("calling sata with read(%d, %p[:%d])", sector, raw_data(string_data), len(string_data))
						read_bytes, sata_error := sata_read(sector, string_data)
						header := cmd_write_target.header
						header.complete = true
						header.pending = false
						kprintfln_exclusive("read sata results %v %v", read_bytes, sata_error)
						switch sata_error {
							case .OK:
								header.status = .OK
							case .INVALID_INPUT:
								header.status = .INVALID_RANGE
							case .NO_SATA_DEVICE_INITIALIZED:
								header.status = .HW_UNINITIALIZED
							case .SATA_SETUP_ERROR:
								header.status = .KERNEL_MISCONFIGURED
							case .ALL_SLOTS_TAKEN:
								header.status = .TIMEOUT
							case .TIMEOUT:
								header.status = .TIMEOUT
							case .IO_ERROR:
								header.status = .EXTERNAL_ERROR
							case .RESTART_REQUIRED:
								header.status = .RETRY
						}
						cmd_write_target.data1 = u64(read_bytes)
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
					} else {
						header.pending = false
						header.complete = true
						header.status = .INVALID_RANGE
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
					}
				case:
					header := header
					header.complete = true
					header.pending = false
					header.status = .INVALID_OPCODE
					intrinsics.atomic_store(&cmd_write_target.header, header)
			}
		} else if header.complete {
			// the user might not have acknowledged receipt yet. 
			continue
		} else {
			break
		}
	}

	my_core_info.in_syscall = false
	sysret_hatch(user_rip, transmute(u64)USERMODE_FLAGS, user_stack, 0)
}

@(link_section=".usermode_data")
syscommands: ^SysCommandPage

@(link_section=".usermode_text")
usermode_entry :: proc "naked" () {
	(asm(syscommands_ptr: ^^SysCommandPage) [#preserve %rdi] {
		mov [syscommands_ptr], %rdi
	})(&syscommands)
	#force_no_inline usermode_code()
}

syscall_exec :: asm() [#volatile,
	#clobber memory,
	#clobber %flags,
	#clobber %rax,
	#clobber %rbx,
	#clobber %rcx,
	#clobber %rdx,
	#clobber %rsi,
	#clobber %rdi,
	#clobber %rbp,
	#clobber %r8,
	#clobber %r9,
	#clobber %r10,
	#clobber %r11,
	#clobber %r12,
	#clobber %r13,
	#clobber %r14,
	#clobber %r15,
	#clobber %ymm1,
	#clobber %ymm2,
	#clobber %ymm3,
	#clobber %ymm4,
	#clobber %ymm5,
	#clobber %ymm6,
	#clobber %ymm7,
	#clobber %ymm8,
	#clobber %ymm9,
	#clobber %ymm10,
	#clobber %ymm11,
	#clobber %ymm12,
	#clobber %ymm13,
	#clobber %ymm14,
	#clobber %ymm15,
] {
	#byte 0x0F// syscall https://github.com/odin-lang/Odin/issues/8287
	#byte 0x05
}
@(link_section=".usermode_data")
usermode_test_string := "hello, world!\n"

@(link_section=".usermode_text")
usermode_code :: proc "contextless" () {
	sector: [512]u8 = ---
	memfill_u8(raw_data(sector[:]), 0, u64(len(sector)))
	sector[511] = 0xcc
	sector[510] = 0xfa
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
	/*

	for !intrinsics.atomic_load(&syscommands.commands[1].header).complete {pause()}

	syscommands.commands[0].data2 = transmute(u64)RectBoundsX{50, 600}
	syscommands.commands[0].data3 = transmute(u64)RectBoundsY{50, 60}
	*/
	// periodically heartbeat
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
