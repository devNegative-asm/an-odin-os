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
// HLT sleeps until an interrupt and then resumes at the next instruction.
hlt :: asm() [#volatile, #clobber memory] {
	hlt
	nop
}
pause :: asm() [#volatile] {
	pause
}

load_idt :: asm(descriptor: ^IDT_DESCRIPTOR) [#volatile, #clobber memory] {
	lidt [descriptor]:u64
}
load_gdt :: asm(descriptor: ^GDT_DESCRIPTOR) [#volatile, #clobber memory] {
	lgdt [descriptor]:u64
}
load_task_register :: asm(offset: u16) [#volatile, #clobber memory, offset = %ax] {
	ltr %ax
}
enable_interrupts :: asm() [#volatile] {
	sti
}
disable_interrupts :: asm() [#volatile] {
	cli
}
direct_store_low_u64 :: proc(addr: rawptr, value: any) {
	assert(runtime.__type_info_of(value.id).size >= 4)
	val: u64
	mem.copy_non_overlapping(&val, value.data, 4)
	intrinsics.volatile_store(cast(^u64)addr, val)
}
direct_store_low_u32 :: proc(addr: rawptr, value: any) {
	assert(runtime.__type_info_of(value.id).size >= 4)
	val: u32
	mem.copy_non_overlapping(&val, value.data, 4)
	intrinsics.volatile_store(cast(^u32)addr, val)
}
direct_store_low_u16 :: proc(addr: rawptr, value: any) {
	assert(runtime.__type_info_of(value.id).size >= 1)
	val: u16
	mem.copy_non_overlapping(&val, value.data, 1)
	intrinsics.volatile_store(cast(^u16)addr, val)
}
direct_store_low_u8 :: proc(addr: rawptr, value: any) {
	assert(runtime.__type_info_of(value.id).size >= 1)
	val: u8
	mem.copy_non_overlapping(&val, value.data, 1)
	intrinsics.volatile_store(cast(^u8)addr, val)
}

interrupt_save_everything :: asm() [#volatile, #clobber memory, #align_stack, #preserve %rax, #preserve %rcx, #preserve %rdx, #preserve %rbx, #preserve %rbp, #preserve %rsi, #preserve %rdi, #preserve %r8, #preserve %r9, #preserve %r10, #preserve %r11, #preserve %r12, #preserve %r13, #preserve %r14, #preserve %r15] {
	push %rax
	push %rcx
	push %rdx
	push %rbx
	push %rbp
	push %rsi
	push %rdi
	push %r8
	push %r9
	push %r10
	push %r11
	push %r12
	push %r13
	push %r14
	push %r15
	mov %rbp, %rsp
	sub %rsp, (32 * 16)
	vmovups [%rsp+32*0x0], %ymm0
	vmovups [%rsp+32*0x1], %ymm1
	vmovups [%rsp+32*0x2], %ymm2
	vmovups [%rsp+32*0x3], %ymm3
	vmovups [%rsp+32*0x4], %ymm4
	vmovups [%rsp+32*0x5], %ymm5
	vmovups [%rsp+32*0x6], %ymm6
	vmovups [%rsp+32*0x7], %ymm7
	vmovups [%rsp+32*0x8], %ymm8
	vmovups [%rsp+32*0x9], %ymm9
	vmovups [%rsp+32*0xA], %ymm10
	vmovups [%rsp+32*0xB], %ymm11
	vmovups [%rsp+32*0xC], %ymm12
	vmovups [%rsp+32*0xD], %ymm13
	vmovups [%rsp+32*0xE], %ymm14
	vmovups [%rsp+32*0xF], %ymm15
	// if we want to store more here, we can, eg: fs, gs segment bases, x87 state or whatever
	sub %rsp, 0x160
	cld

}

interrupt_restore_everything :: asm() [#volatile, #clobber memory, #preserve %rdi, #preserve %rbp, #preserve %rdx] {
	#byte 0x48 #byte 0x81 #byte 0xc4 #byte 0x60 #byte 0x01 #byte 0x00 #byte 0x00 // add %rsp, 0x160
	vmovups %ymm0, [%rsp+32*0x0]
	vmovups %ymm1, [%rsp+32*0x1]
	vmovups %ymm2, [%rsp+32*0x2]
	vmovups %ymm3, [%rsp+32*0x3]
	vmovups %ymm4, [%rsp+32*0x4]
	vmovups %ymm5, [%rsp+32*0x5]
	vmovups %ymm6, [%rsp+32*0x6]
	vmovups %ymm7, [%rsp+32*0x7]
	vmovups %ymm8, [%rsp+32*0x8]
	vmovups %ymm9, [%rsp+32*0x9]
	vmovups %ymm10, [%rsp+32*0xA]
	vmovups %ymm11, [%rsp+32*0xB]
	vmovups %ymm12, [%rsp+32*0xC]
	vmovups %ymm13, [%rsp+32*0xD]
	vmovups %ymm14, [%rsp+32*0xE]
	vmovups %ymm15, [%rsp+32*0xF]
	#byte 0x48 #byte 0x81 #byte 0xC4 #byte 0x00 #byte 0x02 #byte 0x00 #byte 0x00// add %rsp, (32 * 16)
	pop %r15
	pop %r14
	pop %r13
	pop %r12
	pop %r11
	pop %r10
	pop %r9
	pop %r8
	pop %rdi
	pop %rsi
	pop %rbp
	pop %rbx
	pop %rdx
	pop %rcx
	pop %rax
}

iretq :: asm() -> ! [#volatile, #clobber memory] {
	iretq
}

hcf :: asm() -> ! [#volatile, #clobber memory] {
	cli
.halt:
	hlt
	jmp .halt
}

unexpected_interrupt_entry :: proc "naked" () -> ! {
	hcf()
}

flush_caches :: asm () [#volatile] {
	wbinvd // writeback and invalidate all caches
}

flush_tlb :: asm (virtual_address: rawptr) [#volatile] {
	invlpg [virtual_address] // flush tlb
}

CPUID_01_Info :: struct {
	using eax: bit_field u32 {
		stepping_id: uint | 4,
		model: uint | 4,
		family_id: uint | 4,
		processor_type: uint | 2,
		reserved: uint | 2,
		e_model_id: uint | 4,
		e_family_id: uint | 8,
		reserved_2: uint | 4,
	},
	using ebx: bit_field u32 {
		brand_index: uint | 8,
		cache_line_size_in_bytes_over_8: uint | 8,
		max_addressable_logical_ids: uint | 8,
		initial_apic_id: uint | 8
	},
	using ecx: bit_field u32 {
		supports_sse3: bool | 1,
		supports_pclmulqdq: bool | 1,
		supports_dtes64: bool | 1,
		supports_monitor_mwait: bool | 1,
		supports_ds_cpl: bool | 1,
		supports_vmx: bool | 1,
		supports_smx: bool | 1,
		supports_est: bool | 1,
		supports_tm2: bool | 1,
		supports_ssse3: bool | 1,
		supports_cntx_id: bool | 1,
		supports_sdbg: bool | 1,
		supports_fma3: bool | 1,
		supports_cmpxchg_16b: bool | 1,
		supports_xtpr: bool | 1,
		supports_pdcm: bool | 1,
		reserved_3: bool | 1,
		supports_pcid: bool | 1,
		supports_dca: bool | 1,
		supports_sse4_1: bool | 1,
		supports_sse4_2: bool | 1,
		supports_x2_apic: bool | 1,
		supports_movbe: bool | 1,
		supports_popcnt: bool | 1,
		supports_tsc_deadline: bool | 1,
		supports_aesni: bool | 1,
		supports_xsave: bool | 1,
		supports_osxsave: bool | 1,
		supports_avx: bool | 1,
		supports_f16c: bool | 1,
		supports_rdrand: bool | 1,
		hypervisor_present: bool | 1,
	},
	using edx: bit_field u32 {
		supports_x87fpu: bool | 1,
		supports_v8086_enhancements: bool | 1,
		supports_de: bool | 1,
		supports_pse: bool | 1,
		supports_rdtsc: bool | 1,
		supports_msr: bool | 1,
		supports_pae: bool | 1,
		supports_mce: bool | 1,
		supports_cmpxchg_8b: bool | 1,
		supports_apic: bool | 1,
		reserved_4: bool | 1,
		supports_sysenter_sysexit: bool | 1,
		supports_mtrr: bool | 1,
		supports_page_global_enable: bool | 1,
		supports_mca: bool | 1,
		supports_cmov: bool | 1,
		supports_pat: bool | 1,
		supports_pse_36: bool | 1,
		supports_psn: bool | 1,
		supports_clflush: bool | 1,
		reserved_5: bool | 1,
		supports_ds: bool | 1,
		supports_acpi_thermal_control: bool | 1,
		supports_mmx: bool | 1,
		supports_fxsr: bool | 1,
		supports_sse: bool | 1,
		supports_sse2: bool | 1,
		supports_ss: bool | 1,
		supports_htt: bool | 1,
		supports_tm: bool | 1,
		supports_ia64_emulation: bool | 1,
		supports_pbe: bool | 1,
	}
}

cpuid_01 :: proc "contextless" () -> (rv: CPUID_01_Info) {
	(asm (rv: ^CPUID_01_Info) [#clobber %rax, #clobber %rbx, #clobber %rcx, #clobber %rdx] {
		mov %eax, 1
		mov %ecx, 0
		cpuid;
		mov [rv], %eax
		mov [rv + 0x04], %ebx
		mov [rv + 0x08], %ecx
		mov [rv + 0x0c], %edx
	})(&rv)
	return
}

read_msr :: asm(msr: u32) -> (value: u64) [msr = %ecx, value = %rax, #clobber %rdx, #clobber %flags] {
	rdmsr
	shl %rdx, 32
	add %rax, %rdx
}

write_msr :: asm(msr: u32, value: u64) [msr = %ecx, value = %rax, #clobber %rdx, #clobber %flags] {
	mov %rdx, %rax
	shr %rdx, 32
	wrmsr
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

// interrupts must be disabled
read_cmos_register :: proc "contextless" (register_number: u8) -> u8 {
	out_byte(0x70, register_number)
	pause()
	return in_byte(0x71)
}

import "core:mem"
import "base:runtime"
import "base:intrinsics"
import "core:time/datetime"

// this doesn't know what timezone so *shrug*
read_rtc :: proc "contextless" () -> (result: datetime.DateTime) {
	format :bit_field u8 {
		_: int | 1,
		_24h: bool | 1,
		binary_mode: bool | 1,
	} = auto_cast read_cmos_register(0x0B);
	

	// wait for the next update to finish
	for (read_cmos_register(0x0A) & 0x80) == 0 { pause() }
	for (read_cmos_register(0x0A) & 0x80) != 0 { pause() }

	// 0x00      Seconds             0–59
	// 0x02      Minutes             0–59
	// 0x04      Hours               0–23 in 24-hour mode, 
	//                               1–12 in 12-hour mode, highest bit set if pm
	// 0x06      Weekday             1–7, Sunday = 1
	// 0x07      Day of Month        1–31
	// 0x08      Month               1–12
	// 0x09      Year                0–99
	// 0x32      Century (maybe)     19–20?

	// Status Register B, Bit 1 (value = 2): Enables 24 hour format if set

	if (format.binary_mode) {
		result.second = auto_cast read_cmos_register(0x00)
		result.minute = auto_cast read_cmos_register(0x02)
		
		hour := cast(i8)read_cmos_register(0x04)
		if format._24h {
			result.hour = hour
		} else {
			if hour < 0 {
				result.hour = ((hour & 0x7f)%12) + 12
			} else {
				result.hour = hour%12
			}
		}
		result.day = auto_cast read_cmos_register(0x07)
		result.month = auto_cast read_cmos_register(0x08)
		year_low := read_cmos_register(0x09)
		year_high := read_cmos_register(0x32)
		result.year = i64(year_low) + 100 * i64(year_high)
		return
	} else {
		second := read_cmos_register(0x00)
		minute := read_cmos_register(0x02)
		hour := cast(i8)read_cmos_register(0x04)
		day := read_cmos_register(0x07)
		month := read_cmos_register(0x08)
		year_low := read_cmos_register(0x09)
		year_high := read_cmos_register(0x32)

		result.second = i8((second & 0x0f) + 10*(second>>4))
		result.minute = i8((minute & 0x0f) + 10*(minute>>4))
		result.day = i8((day & 0x0f) + 10*(day>>4))
		result.month = i8((month & 0x0f) + 10*(month>>4))
		result.year = i64(year_low & 0x0f) + 10*i64(year_low >> 4) + 100*i64(year_high & 0x0f) + 1000*i64(year_high >> 4)
		if format._24h {
			result.hour = i8((hour & 0x0f) + 10*(hour>>4))
		} else {
			if hour < 0 {
				hour = hour & 0x7f
				result.hour = (i8((hour & 0x0f) + 10*(hour>>4))%12) + 12
			} else {
				result.hour = i8((hour & 0x0f) + 10*(hour>>4))%12
			}
		}
		return
	}

}
