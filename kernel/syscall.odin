package kernel

import "core:slice"
import "base:intrinsics"
USERMODE_FLAGS :: RFlags{
	.reserved_must_be_1,
	.interrupt,
}
MIN_USERMODE_ADDRESS :: (1 << 33)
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
	PAGE_FAULT,
	OUT_OF_MEMORY,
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
	syscall_hatch :: asm () [#align_stack, #preserve %rcx, #preserve %rsp] {
		// First of all we need a stack, but rcx has our return address.
		mov %rbx, %rsp
		mov %rsi, %rcx
		mov %rdi, [0x27018]
		rdtscp
		// our cpu index is in rcx
		add %rcx, %rcx
		mov %rsp, [%rdi + %rcx*8 + 8]
		mov %rdi, %rbx
		call syscall_entry_phase_2
	}
	syscall_hatch()
}
syscall_entry_phase_2 :: proc "contextless" (user_stack: uintptr, user_rip: uintptr) {
	context = kernel_default_context
	// we're on the hardware stack, but there's a small issue. If the user requested a syscall that suspends, we don't have a kernel task set up to handle it.
	// let's create one.
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	user_task := per_core_info.current_task.(^UserTask)
	user_task.syscall_user_rip = user_rip
	user_task.syscall_user_stack = user_stack
	kernel_task, kernel_task_alloc_error := new(KernelTask)
	// flag all syscalls as having failed
	if kernel_task_alloc_error != .None {
		for &call in user_task.user_commandpage.pointer.commands {
			if call.pending {
				header := call.header
				header.complete = true
				header.status = .RETRY
				header.pending = false
				intrinsics.atomic_store(&call.header, header)
			}		 
		}
		sysret_hatch(user_rip, transmute(u64)USERMODE_FLAGS, user_stack, 0)
	}
	task_stack, task_stack_error := make_aligned([]u8, 4096*4, 4096)
	if task_stack_error != .None {
		free(kernel_task)
		for &call in user_task.user_commandpage.pointer.commands {
			if call.pending {
				header := call.header
				header.complete = true
				header.status = .RETRY
				header.pending = false
				intrinsics.atomic_store(&call.header, header)
			}		 
		}
		sysret_hatch(user_rip, transmute(u64)USERMODE_FLAGS, user_stack, 0)
	}
	kernel_task.blocked_user_task = user_task
	kernel_task.page_table_base = get_page_table_base()
	kernel_task.stack_pointer = u64(uintptr(raw_data(task_stack))) + u64(len(task_stack))
	kernel_task.stack_start = auto_cast &task_stack[0]
	kernel_task.stack_was_allocated = true
	per_core_info.current_task = kernel_task
	// now I guess we need to execute that
	(asm(new_stack: u64) [#align_stack, #volatile] {
		mov %rsp, new_stack
		call syscall_entry_phase_3
	})(kernel_task.stack_pointer)

}
syscall_entry_phase_3 :: proc "contextless" () {
	context = kernel_default_context
	syscall_body()
	syscall_exit_phase_4()
}

syscall_exit_phase_4 :: proc "contextless" () {
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	task := per_core_info.current_task.(^KernelTask)
	user_task := task.blocked_user_task
	user_stack := user_task.syscall_user_stack
	user_rip := user_task.syscall_user_rip
	// I want to free task.stack_start, but freeing it could trash the stack before it returns. Swap to the user task's interrupt stack for scratch space just to do that.
	(asm(interrupt_stack: uintptr, kernel_task: ^KernelTask, user_stack, user_rip: uintptr) [#volatile, #align_stack] {
		mov %rdi, kernel_task
		mov %rsi, user_stack
		mov %rdx, user_rip
		mov %rsp, interrupt_stack
		call syscall_exit_phase_5
	})(
		uintptr(raw_data(user_task.interrupt_stack.blob[:])) + uintptr(len(user_task.interrupt_stack.blob)),
		task,
		user_stack,
		user_rip,
	)
}

syscall_exit_phase_5 :: proc "contextless" (task: ^KernelTask, user_stack, user_rip: uintptr) {
	context = kernel_default_context
	free(task.stack_start)
	user_task := task.blocked_user_task
	per_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	per_core_info.current_task = user_task
	free(task)
	sysret_hatch(user_rip, transmute(u64)USERMODE_FLAGS, user_stack, 0)
}

valid_user_address :: proc "contextless" (#any_int address: i64) -> bool {
	canonical := (address << 16) >> 16
	address_bits := ((1 << 48) - 1) & address
	return address == canonical && address_bits >= MIN_USERMODE_ADDRESS
}
valid_user_slice :: proc {
	valid_user_slice_explicit,
	valid_user_slice_genslice,
}
valid_user_slice_slice :: proc "contextless" (slc: []u8) -> bool {
	return #force_inline valid_user_slice_explicit(uintptr(raw_data(slc)), len(slc))
}
valid_user_slice_genslice :: proc "contextless" (slc: $S/[]$T) -> bool {
	new_len, overflowed := intrinsics.overflow_mul(len(slc), size_of(T))
	if overflowed do return false
	return #force_inline valid_user_slice_explicit(uintptr(raw_data(slc)), new_len)
}
valid_user_slice_explicit :: proc "contextless" (#any_int address: i64, #any_int length: i64) -> bool {
	end_addr, overflowed := intrinsics.overflow_add(u64(address), u64(length - 1))
	return length == 0 || (valid_user_address(address) && length > 0 && length < (1 << 48) && valid_user_address(i64(end_addr)) && !overflowed)
}

syscall_body :: proc () {
	my_core_info := &interrupt_globals.per_core_info[get_cpu_index()]
	kernel_task := my_core_info.current_task.(^KernelTask)
	command_page := kernel_task.blocked_user_task.user_commandpage.pointer
	for &cmd_write_target, syscall_index in command_page.commands {
		command := cmd_write_target
		kernel_task.syscall_index = syscall_index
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
					if !valid_user_slice(string_data) {
						header.pending = false
						header.complete = true
						header.status = .INVALID_RANGE
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
						continue
					}
					if len(string_data) >= 16000 {
						header.pending = false
						header.complete = true
						header.status = .OUT_OF_MEMORY
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
						continue
					}
					fof :^FreeOnFaultList= new(FreeOnFaultList)
					if fof == nil {
						header.pending = false
						header.complete = true
						header.status = .OUT_OF_MEMORY
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
						continue
					}
					fof.next = kernel_task.free_on_fault
					kernel_task.free_on_fault = fof
					buffer := make([]u8, len(string_data))
					if buffer == nil {
						kernel_task.free_on_fault = fof.next
						free(fof)
						header.pending = false
						header.complete = true
						header.status = .OUT_OF_MEMORY
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
						continue
					}
					fof.pointer = raw_data(buffer)
					copy(buffer[:], string_data)
					kprint_exclusive(transmute(string)buffer)
					kernel_task.free_on_fault = fof.next
					free(fof)
					delete(buffer)
					intrinsics.atomic_store_explicit(&cmd_write_target.header, success_header, .Release)
				case .DRAW_RECT:
					color := transmute(Color)u32(command.data1)
					horiz := transmute(RectBoundsX)command.data2
					vert := transmute(RectBoundsY)command.data3
					vbe_mode := vbe_mode_info^
					y0 := u32(clamp(vert.y0, 0, i32(vbe_mode.y_resolution)))
					y1 := u32(clamp(vert.y1, 0, i32(vbe_mode.y_resolution)))
					x0 := u32(clamp(horiz.x0, 0, i32(vbe_mode.x_resolution)))
					x1 := u32(clamp(horiz.x1, 0, i32(vbe_mode.x_resolution)))
					if x1 >= x0 {
						w := intrinsics.saturating_sub(x1, x0)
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
					} else {
						header := success_header
						header.status = .INVALID_RANGE
						intrinsics.atomic_store_explicit(&cmd_write_target.header, header, .Release)
					}
				case .READ_SECTOR:

					sector := transmute(int)command.data1
					string_data := (transmute([^]u8)command.data2)[:command.data3]
					if valid_user_slice(string_data) {
						// prefault the destination so we don't fault with any important locks held in the sata driver
						cmd_write_target.header.pending = false
						intrinsics.atomic_thread_fence(.Release)
						slice.zero(string_data)
						read_bytes, sata_error := sata_read(sector, string_data)
						header := cmd_write_target.header
						header.complete = true
						header.pending = false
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

@(link_section=".usermode_data")
sector: [512]u8

@(link_section=".usermode_data")
us_text: [1025]u8

@(link_section=".usermode_data")
hexit:="0123456789ABCDEF"

@(link_section=".usermode_text")
usermode_code :: proc "contextless" () {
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
	syscommands.commands[1].data2 = transmute(u64)RectBoundsX{50, 1000}
	syscommands.commands[1].data3 = transmute(u64)RectBoundsY{600, 620}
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
		// pending = true,
	}, .Release)
	syscall_exec()
	/*

	for !intrinsics.atomic_load(&syscommands.commands[1].header).complete {pause()}

	syscommands.commands[0].data2 = transmute(u64)RectBoundsX{50, 600}
	syscommands.commands[0].data3 = transmute(u64)RectBoundsY{50, 60}
	*/
	// periodically heartbeat
	if false do for {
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

	bad_addr := cast(proc "contextless" ())rawptr(uintptr(u16(sector[510]) << 8 | u16(sector[511])))
	bad_addr()
	return
}
