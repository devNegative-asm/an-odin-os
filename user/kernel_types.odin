package user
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
Color :: struct {
	b,g,r,a: u8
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
us_text: [1025]u8
sector: [512]u8

pause :: asm() [#volatile] {
	pause
}
rdtsc :: asm() -> (timestamp: u64) [timestamp = %rax, #clobber %rdx, #clobber %flags] {
	rdtsc
	shl %rdx, 32
	add %rax, %rdx
}

rdtscp :: asm() -> (timestamp: u64, cpu_index: u32) [timestamp = %rax, cpu_index = %rcx, #clobber %rdx, #clobber %flags] {
	rdtscp
	shl %rdx, 32
	add %rax, %rdx
}
