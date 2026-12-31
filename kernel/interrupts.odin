package kernel

import "core:mem"
import "core:fmt"
import "base:runtime"
import "base:intrinsics"
import "../page_allocator"


IDT_DESCRIPTOR :: struct #packed {
	size: u16, // One less than the size of the IDT in bytes
	offset: rawptr,
}
GDT_DESCRIPTOR :: distinct IDT_DESCRIPTOR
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
SEGMENT_DESCRIPTOR :: bit_field u64 {
	limit_low: u16 | 16,
	base_address_low: u32 | 24,
	accessed_flag: bool | 1,
	writeable_data_readable_code: bool | 1,
	conforming: bool | 1,
	executable: bool | 1,
	is_code_or_data_segment: bool | 1,
	privelege_level: uint | 2,
	present: bool | 1,
	limit_high: u32 | 4,
	avl: bool | 1,
	long_mode: bool | 1,
	db: bool | 1,
	granularity: bool | 1,
	base_high: u8 | 8,
}
TSS_DESCRIPTOR :: struct #packed {
	segment: SEGMENT_DESCRIPTOR,
	base_upper: u32,
	reserved: u32,
}
GDT :: struct #packed {
	null: SEGMENT_DESCRIPTOR,
	code32: SEGMENT_DESCRIPTOR,
	code64: SEGMENT_DESCRIPTOR,
	data32: SEGMENT_DESCRIPTOR,
	user_data64: SEGMENT_DESCRIPTOR,
	user_code64: SEGMENT_DESCRIPTOR,
	code16: SEGMENT_DESCRIPTOR,
	data16: SEGMENT_DESCRIPTOR,
	tss: [0]TSS_DESCRIPTOR,
}
INTERRUPT_STACK_SIZE :: 16 * 1024
#assert(INTERRUPT_STACK_SIZE >= 40 + 15*8 + 512 + 256 + 1024)
#assert(size_of(TSS_DESCRIPTOR) == 16)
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
CODE_SEGMENT_SELECTOR :: u16(offset_of((GDT{}).code64))
TIMER_VECTOR :: 0x20
PS2_KEYBOARD_VECTOR :: 0x21
SPURIOUS_VECTOR :: 0xff
SELF_IPI_VECTOR :: 0xfe

DE_VECTOR :: 0
DB_VECTOR :: 1
NMI_VECTOR :: 2
BP_VECTOR :: 3
OF_VECTOR :: 4
BR_VECTOR :: 5
UD_VECTOR :: 6
NM_VECTOR :: 7
DF_VECTOR :: 8
TS_VECTOR :: 10
NP_VECTOR :: 11
SS_VECTOR :: 12
GP_VECTOR :: 13
PF_VECTOR :: 14
MF_VECTOR :: 16
AC_VECTOR :: 17
MC_VECTOR :: 18
XM_VECTOR :: 19
VE_VECTOR :: 20
CP_VECTOR :: 21
HV_VECTOR :: 28
VC_VECTOR :: 29
SX_VECTOR :: 30

APIC_BASE_MSR :u32: 0x1B
APIC_REGISTERS_BASE :u32: 0x800
APIC_REGISTERS_END :u32: 0xBFF
APIC_LOCAL_ID_REGISTER :u32: (APIC_REGISTERS_BASE + 0x02)
APIC_LOCAL_VERSION_REGISTER :u32: (APIC_REGISTERS_BASE + 0x03)
APIC_TASK_PRIORITY_REGISTER :u32: (APIC_REGISTERS_BASE + 0x08)
APIC_PROCESSOR_PRIORITY_REGISTER :u32: (APIC_REGISTERS_BASE + 0x0A)
APIC_END_OF_INTERRUPT_REGISTER :u32: (APIC_REGISTERS_BASE + 0x0B)
APIC_LOGICAL_DESTINATION_REGISTER :u32: (APIC_REGISTERS_BASE + 0x0D)
APIC_SPURIOUS_INTERRUPT_VECTOR_REGISTER :u32: (APIC_REGISTERS_BASE + 0x0F)
APIC_ERROR_STATUS_REGISTER :u32: (APIC_REGISTERS_BASE + 0x28)
APIC_INTERRUPT_COMMAND_REGISTER :u32: (APIC_REGISTERS_BASE + 0x30)
APIC_LVT_TIMER_REGISTER :u32: (APIC_REGISTERS_BASE + 0x32)
APIC_LVT_THERMAL_SENSOR_REGISTER :u32: (APIC_REGISTERS_BASE + 0x33)
APIC_LVT_PERFORMANCE_MONITORING_REGISTER :u32: (APIC_REGISTERS_BASE + 0x34)
APIC_LVT_LINT_0_REGISTER :u32: (APIC_REGISTERS_BASE + 0x35)
APIC_LVT_LINT_1_REGISTER :u32: (APIC_REGISTERS_BASE + 0x36)
APIC_LVT_LINT_ERROR_REGISTER :u32: (APIC_REGISTERS_BASE + 0x37)
APIC_TIMER_INITIAL_COUNT_REGISTER :u32: (APIC_REGISTERS_BASE + 0x38)
APIC_TIMER_CURRENT_COUNT_REGISTER :u32: (APIC_REGISTERS_BASE + 0x39)
APIC_TIMER_DIVIDE_CONFIG_REGISTER :u32: (APIC_REGISTERS_BASE + 0x3E)
APIC_SELF_IPI_REGISTER :u32: (APIC_REGISTERS_BASE + 0x3F)

IA32_STAR_MSR :: 0xC0000081
IA32_LSTAR_MSR :: 0xC0000082
IA32_CSTAR_MSR :: 0xC0000083
IA32_SFMASK_MSR :: 0xC0000084
IA32_TSC_AUX_MSR :: 0xC0000103

RSDP :: struct #packed {
	signature: [8]u8, // "RSD PTR "
	checksum: u8,
	oem_id: [6]u8,
	revision: u8,
	rsdt_addr: u32,
	// when revision >= 2
	length: u32,
	xsdt_addr: rawptr,
	extended_checksum: u8,
	reserved: [3]u8,
}
RSDT_Header :: struct #packed {
	signature: [4]u8 `fmt:"s"`,
	length: u32,
	revision: u8,
	checksum: u8,
	oem_id: [6]u8 `fmt:"s"`,
	oem_table_id: [8]u8 `fmt:"s"`,
	oem_revision: u32,
	creator_id: u32,
	creator_revision: u32,
}
ACPI_APIC_Header :: struct #packed {
	header: RSDT_Header,
	// neither of these are really relevant. local_apic_addr is for memory mapped xAPIC, not x2APIC
	local_apic_addr: u32,
	flags: u32
}
GenericAddressStructure :: struct #packed {
	address_space: enum u8 {
		SYSTEM_MEMORY,
		SYSTEM_IO,
		PCI_CONFIGURATION,
		EMBEDDED_CONTROLLER,
		SYSTEM_MANAGEMENT_BUS,
		SYSTEM_CMOS,
		PCI_DEVICE_BAR_TARGET,
		INTELLIGENT_PLATFORM_MANAGEMENT_INFRASTRUCTURE,
		GENERAL_PURPOSE_IO,
		GENERIC_SERIAL_BUS,
		PLATFORM_COMMUNICATION_CHANNEL,
	},
	bit_width: u8,
	bit_offset: u8,
	access_size: u8,
	address: u64,
}
FADT :: struct #packed {
	header: RSDT_Header,
	firmware_ctrl: u32,
	dsdt: u32,
	reserved: u8,
	preferred_power_management_profile: u8,
	sci_interrupt: u16,
	smi_command_port: u32,
	acpi_enable: u8,
	acpi_disable: u8,
	s4bios_req: u8,
	pstate_control: u8,
	pm1a_event_block: u32,
	pm1b_event_block: u32,
	pm1a_control_block: u32,
	pm1b_control_block: u32,
	pm2_controlb_lock: u32,
	pm_timer_block: u32,
	gpe0_block: u32,
	gpe1_block: u32,
	pm1_event_length: u8,
	pm1_control_length: u8,
	pm2_control_length: u8,
	pm_timer_length: u8,
	gpe0_length: u8,
	gpe1_length: u8,
	gpe1_base: u8,
	c_state_control: u8,
	worst_c2_latency: u16,
	worst_c3_latency: u16,
	flush_size: u16,
	flush_stride: u16,
	duty_offset: u8,
	duty_width: u8,
	day_alarm: u8,
	month_alarm: u8,
	century: u8,
	boot_architecture_flags: u16,
	reserved2: u8,
	flags: u32,
	ResetReg: GenericAddressStructure,
	resetvalue: u8,
	reserved3: [3]u8,
	x_firmwarecontrol: u64,
	x_dsdt: u64,
	x_pm1a_event_block: GenericAddressStructure,
	x_pm1b_event_block: GenericAddressStructure,
	x_pm1a_control_block: GenericAddressStructure,
	x_pm1b_control_block: GenericAddressStructure,
	x_pm2_control_block: GenericAddressStructure,
	x_pm_timer_block: GenericAddressStructure,
	x_gpe0_block: GenericAddressStructure,
	x_gpe1_block: GenericAddressStructure,
}

INTERRUPT_DESCRIPTOR_TABLE :: struct #align(4096) {
	table: [256]INTERRUPT_DESCRIPTOR
}
#assert(size_of(INTERRUPT_DESCRIPTOR_TABLE) == 4096)

CPU_APIC_PAIR :: struct {
	cpu: u32,
	apic: u32,
	stack: rawptr
}

InterProcessorInterruptCommand :: bit_field u64 {
	vector: u8 | 8,
	delivery_mode: enum u8 {
		FIXED,
		RESERVED_1,
		SMI,
		RESERVED_3,
		NMI,
		INIT,
		STARTUP,
		RESERVED_7
	} | 3,
	destination_mode_logical: bool | 1,
	reserved0: u8 | 2,
	level: enum u8 {
		DEASSERT,
		ASSERT,
	} | 1,
	trigger_level: enum u8 {
		EDGE,
		LEVEL,
	} | 1,
	reserved1: u8 | 2,
	destination_shorthand: enum u8 {
		NONE,
		SELF,
		ALL_INCLUDING_SELF,
		ALL_EXCLUDING_SELF,
	} | 2,
	reserved2: uint | 12,
	destination_field: u32 | 32,
}

set_interrupt_gate :: proc "contextless" (vector: int, handler: proc "naked" () -> !, ist_index: u8) {
	address := transmute(u64)handler
	entry := &interrupt_globals.IDT.table[vector]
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

PerCoreInfo :: struct {
	current_task: Task,	
}

interrupt_globals : struct {
	gdt: ^GDT,
	gdt_descriptor: GDT_DESCRIPTOR,
	IDT: INTERRUPT_DESCRIPTOR_TABLE,
	IDT_DESC: IDT_DESCRIPTOR,
	timer_ticks: u64,
	num_cpus: int,
	startup_apic_and_cpus: [dynamic; 256]CPU_APIC_PAIR,
	per_core_info: [256]PerCoreInfo,
	self_ipi_test: bool,
	core_count_rendezvous: int,
	rsdp: ^RSDP,
	fadt: ^FADT,
	acpi_timer_frequency: int,
	tsc_frequency: int,
	apic_crystal_frequency: int,
	initial_cpu_index: int,
	tss_descriptors: []TSS_DESCRIPTOR,
	ap_cores_released: bool
}

init_x2_apic :: proc(temp_buffer: []u8) {
	APIC_BASE :: bit_field u64 {
		reserved_0: u8 | 8,
		bsp: bool | 1,
		reserved_1: bool | 1,
		extd_x2apic: bool | 1,
		xapic_enable: bool | 1,
		apic_base: uintptr | 24,
		reserved_2: uint | 28,
	}
	apic_base_val := transmute(APIC_BASE)read_msr(APIC_BASE_MSR)
	apic_base_val.xapic_enable = true
	apic_base_val.extd_x2apic = true
	write_msr(APIC_BASE_MSR, transmute(u64)apic_base_val)
	apic_base_val = transmute(APIC_BASE)read_msr(APIC_BASE_MSR)

	// apic remains disabled until we set bit 8 of the spurious interrupt register.
	// this register also lets us control EOI broadcasting, which I don't think I care about (yet)
	SPURIOUS_INTERRUPT_CONFIG :: bit_field u32 {
		vector: u8 | 8,
		apic_enabled: bool | 1,
		reserved: u8 | 3,
		broadcast_disable: bool | 1,
	}
	spurious := transmute(SPURIOUS_INTERRUPT_CONFIG)cast(u32)read_msr(APIC_SPURIOUS_INTERRUPT_VECTOR_REGISTER)
	spurious.apic_enabled = true
	spurious.vector = 0xff
	spurious.broadcast_disable = false
	write_msr(APIC_SPURIOUS_INTERRUPT_VECTOR_REGISTER, cast(u64)transmute(u32)spurious)

	// mask everything coming from legacy PIC. Otherwise it might send me interrupts that end up going to vectors I haven't assigned
	out_byte(0x21, 0xFF)
	out_byte(0xA1, 0xFF)
	local_id := u32(read_msr(APIC_LOCAL_ID_REGISTER))

	// guess and check. Where is the RSDP table? it can be at some unknown location within 2 ranges and I need to find it.
	edba_ptr := cast([^][16]u8)(uintptr(((cast(^u16)uintptr(0x40E))^))<<4)
	#assert(size_of(RSDT_Header) == 36)
	rsdp_m: Maybe(^RSDP)
	kprint(rawptr(edba_ptr), "\n")
	for offset in 0..<64 {
		maybe := edba_ptr[offset]
		if transmute(string)maybe[:8] == "RSD PTR " {
			rsdp_m = transmute(^RSDP)&edba_ptr[offset]
		}
	}
	if rsdp_m == nil {
		guess_2_ptr := cast([^][16]u8)uintptr(0xE0000)
		kprint(rawptr(guess_2_ptr), "\n")
		for uintptr(guess_2_ptr) < 0x000FFFFF {
			maybe := guess_2_ptr[0]
			if transmute(string)maybe[:8] == "RSD PTR " {
				rsdp_m = transmute(^RSDP)guess_2_ptr
			}
			guess_2_ptr = guess_2_ptr[1:]
		}
	}
	// these pointers might go into unmapped memory. map them before dereferencing
	assert(rsdp_m != nil)
	interrupt_globals.rsdp = rsdp_m.(^RSDP)
	checksum_bytes := (cast([^]u8)interrupt_globals.rsdp)[:20]
	checksum :u8 = 0
	for b in checksum_bytes do checksum += b
	assert(checksum == 0)
	identity_map_page(u64(interrupt_globals.rsdp.rsdt_addr) >> 12, .WRITE_BACK)
	rsdt_header := cast(^RSDT_Header)uintptr(interrupt_globals.rsdp.rsdt_addr)
	assert(rsdt_header.signature == "RSDT")
	checksum_bytes = (transmute([^]u8)rsdt_header)[:rsdt_header.length]
	for b in checksum_bytes do checksum += b
	kprint(fmt.bprintfln(temp_buffer, "%v", rsdt_header^))
	assert(checksum == 0)
	entries := (cast([^]u32)uintptr(interrupt_globals.rsdp.rsdt_addr + size_of(RSDT_Header)))[:(rsdt_header.length - size_of(RSDT_Header)) / size_of(u32)]
	found_apic_table := false
	fadt_m: Maybe(^FADT)
	for entry in entries {
		//find APIC
		header := (cast(^RSDT_Header)uintptr(entry))
		identity_map_page(u64(entry) >> 12, .WRITE_BACK)
		kprint(header.signature[:], "\n")
		if header.signature == "APIC" {
			found_apic_table = true
			offset :uintptr= 0x2C
			for offset + 2 <= uintptr(header.length) {
				CPU_APIC_ENABLE_FLAGS :: bit_field u32 {
					enabled: bool | 1,
					online_capable: bool | 1,
				}
				apic_entry: ^struct #packed {
					entry_type: u8,
					entry_size: u8,
					// the fact this is offset by 2 bytes is weird. The align might make it work, but I'm not taking chances.
					entry: struct #raw_union {
						_0_processor_local_apic: struct #packed {
							acpi_processor_id: u8,
							apic_id: u8,
							flags: CPU_APIC_ENABLE_FLAGS
						},
						_9_processor_local_x2_apic: struct #packed {
							reserved: [2]u8,
							apic_id: u32,
							flags: CPU_APIC_ENABLE_FLAGS,
							acpi_processor_id: u32,
						}
					}
				} = auto_cast (uintptr(entry) + offset)
				if apic_entry.entry_type == 0 && (apic_entry.entry._0_processor_local_apic.flags.enabled || apic_entry.entry._0_processor_local_apic.flags.online_capable) {
					kprint(fmt.bprintfln(temp_buffer, "found a basic apic %v", apic_entry.entry._0_processor_local_apic))
					append(&interrupt_globals.startup_apic_and_cpus, CPU_APIC_PAIR{
						u32(apic_entry.entry._0_processor_local_apic.acpi_processor_id),
						u32(apic_entry.entry._0_processor_local_apic.apic_id),
						nil
					})
				}
				if apic_entry.entry_type == 9 && (apic_entry.entry._9_processor_local_x2_apic.flags.enabled || apic_entry.entry._9_processor_local_x2_apic.flags.online_capable) {
					kprint(fmt.bprintfln(temp_buffer, "found a x2 apic %v", apic_entry.entry._9_processor_local_x2_apic))
					append(&interrupt_globals.startup_apic_and_cpus, CPU_APIC_PAIR{
						apic_entry.entry._9_processor_local_x2_apic.acpi_processor_id,
						apic_entry.entry._9_processor_local_x2_apic.apic_id,
						nil
					})
				}
				offset += uintptr(apic_entry.entry_size)
			}
		} else if header.signature == "FACP" {
			offset :uintptr= 0x24
			fadt_m = cast(^FADT)header
		}
	}
	assert(found_apic_table)
	cpu_index := get_cpu_index(local_id)
	write_msr(IA32_TSC_AUX_MSR, u64(u32(get_cpu_index(local_id))))
	assert(get_cpu_index() == cpu_index)
	interrupt_globals.initial_cpu_index = cpu_index
	interrupt_globals.fadt = fadt_m.(^FADT)
	// kprint(fmt.bprintfln(temp_buffer, "fadt: %#v", interrupt_globals.fadt))
	assert(interrupt_globals.fadt.pm_timer_length == 4)
	// I don't really care if the map fails. As long as reading the timer works, we're good
	map_timer_block()
	acpi_time, acpi_read_success := read_acpi_timer()
	assert(acpi_read_success)
	kprint("# of cpus: ", len(interrupt_globals.startup_apic_and_cpus), "\n")
	interrupt_globals.num_cpus = len(interrupt_globals.startup_apic_and_cpus)

	gdt_size := size_of(GDT) + size_of(TSS_DESCRIPTOR) * interrupt_globals.num_cpus
	gdt_memory, gdt_ok := heap_reserve_static(gdt_size, 16)
	assert(gdt_ok, "GDT IS OK")
	interrupt_globals.gdt = cast(^GDT)gdt_memory
	interrupt_globals.gdt.null = SEGMENT_DESCRIPTOR{}
	interrupt_globals.gdt.code32 = SEGMENT_DESCRIPTOR{
		limit_low = 0xFFFF,
		limit_high = 0xF,
		writeable_data_readable_code = true,
		executable = true,
		is_code_or_data_segment = true,
		privelege_level = 0,
		present = true,
		granularity = true,
		db = true,
		long_mode = false,
	}
	interrupt_globals.gdt.data32 = SEGMENT_DESCRIPTOR{
		limit_low = 0xFFFF,
		limit_high = 0xF,
		writeable_data_readable_code = true,
		executable = false,
		is_code_or_data_segment = true,
		privelege_level = 0,
		present = true,
		granularity = true,
		db = true,
		long_mode = false,
	}
	interrupt_globals.gdt.code64 = SEGMENT_DESCRIPTOR{
		limit_low = 0xFFFF,
		limit_high = 0xF,
		writeable_data_readable_code = true,
		executable = true,
		is_code_or_data_segment = true,
		privelege_level = 0,
		present = true,
		granularity = true,
		long_mode = true,
	}
	interrupt_globals.gdt.user_data64 = interrupt_globals.gdt.data32
	interrupt_globals.gdt.user_code64 = interrupt_globals.gdt.code64
	interrupt_globals.gdt.user_data64.privelege_level = 3
	interrupt_globals.gdt.user_code64.privelege_level = 3

	interrupt_globals.tss_descriptors = (cast([^]TSS_DESCRIPTOR)(uintptr(gdt_memory) + size_of(GDT)))[:interrupt_globals.num_cpus]
	for &tss_descriptor in interrupt_globals.tss_descriptors {
		privilege_stack_memory, privilege_stack_ok := heap_reserve_static(INTERRUPT_STACK_SIZE, 16)
		interrupt_stack_memory, interrupt_stack_ok := heap_reserve_static(INTERRUPT_STACK_SIZE, 16)
		assert(privilege_stack_ok)
		assert(interrupt_stack_ok)
		tss_memory, tss_ok := heap_reserve_static(size_of(TSS64), 16)
		assert(tss_ok)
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
		interrupt_stack_bottom := transmute(uintptr)interrupt_stack_memory
		interrupt_stack_top := interrupt_stack_bottom + INTERRUPT_STACK_SIZE
		tss.rsp[0] = u64(privilege_stack_top)
		tss.ist[0] = u64(interrupt_stack_top)
		tss.io_map_base = size_of(TSS64)
		tss_base := transmute(u64)tss_memory
		tss_descriptor.segment = SEGMENT_DESCRIPTOR{
			limit_low = 0x67,
			base_address_low = u32(tss_base) & 0xFFFFFF,
			accessed_flag = true,
			writeable_data_readable_code = false,
			conforming = false,
			executable = true,
			is_code_or_data_segment = false,
			privelege_level = 0,
			present = true,
			limit_high = 0,
			avl = false,
			long_mode = false,
			db = false,
			granularity = false,
			base_high = u8(tss_base >> 24),
		}
		tss_descriptor.base_upper = u32(tss_base >> 32)
		tss_descriptor.reserved = 0
	}
	interrupt_globals.gdt_descriptor = GDT_DESCRIPTOR{size = u16(gdt_size - 1), offset = gdt_memory}
	for vector in 0..<256 {
		set_interrupt_gate(vector, unexpected_interrupt_entry, 0)
	}
	set_interrupt_gate(TIMER_VECTOR, timer_interrupt_entry, 0)

	/*
	*/
	set_interrupt_gate(BP_VECTOR, trap_interrupt_entry, 0)
	set_interrupt_gate(UD_VECTOR, ud_trap_interrupt_entry, 0)
	set_interrupt_gate(DE_VECTOR, div_by_zero_interrupt_entry, 0)
	set_interrupt_gate(DB_VECTOR, debug_interrupt_entry, 0)
	set_interrupt_gate(NMI_VECTOR, nmi_interrupt_entry, 1)
	set_interrupt_gate(OF_VECTOR, overflow_interrupt_entry, 0)
	set_interrupt_gate(BR_VECTOR, bound_range_interrupt_entry, 0)
	set_interrupt_gate(NM_VECTOR, nm_interrupt_entry, 0)
	set_interrupt_gate(DF_VECTOR, df_interrupt_entry, 1)
	set_interrupt_gate(TS_VECTOR, ts_interrupt_entry, 0)
	set_interrupt_gate(NP_VECTOR, np_interrupt_entry, 0)
	set_interrupt_gate(SS_VECTOR, ss_interrupt_entry, 0)
	set_interrupt_gate(MF_VECTOR, mf_interrupt_entry, 0)
	set_interrupt_gate(AC_VECTOR, ac_interrupt_entry, 0)
	set_interrupt_gate(MC_VECTOR, mc_interrupt_entry, 0)
	set_interrupt_gate(XM_VECTOR, xm_interrupt_entry, 0)
	set_interrupt_gate(VE_VECTOR, ve_interrupt_entry, 0)
	set_interrupt_gate(CP_VECTOR, cp_interrupt_entry, 0)
	set_interrupt_gate(HV_VECTOR, hv_interrupt_entry, 0)
	set_interrupt_gate(VC_VECTOR, vc_interrupt_entry, 0)
	set_interrupt_gate(SX_VECTOR, sx_interrupt_entry, 0)

	
	set_interrupt_gate(PF_VECTOR, page_fault_interrupt_entry, 0)
	set_interrupt_gate(GP_VECTOR, gp_interrupt_entry, 0)
	set_interrupt_gate(PS2_KEYBOARD_VECTOR, keyboard_interrupt_entry, 0)
	set_interrupt_gate(SPURIOUS_VECTOR, spurious_interrupt_entry, 0)
	set_interrupt_gate(SELF_IPI_VECTOR, self_ipi_interrupt_entry, 0)

	load_gdt(&interrupt_globals.gdt_descriptor)
	load_task_register(u16(offset_of((GDT{}).tss) + 16 * uintptr(get_cpu_index())))
	interrupt_globals.IDT_DESC.size = u16(size_of(interrupt_globals.IDT) - 1)
	interrupt_globals.IDT_DESC.offset = rawptr(&interrupt_globals.IDT)
	load_idt(&interrupt_globals.IDT_DESC)

	bootstrap_addr :: 0x27000
	starting_esp_addr :: (bootstrap_addr + 0x08)
	entry_point_64_addr :: (bootstrap_addr + 0x10)
	cpus_list_addr :: (bootstrap_addr + 0x18)
	sanity_addr :: (bootstrap_addr + 0x20)

	for &cpu in interrupt_globals.startup_apic_and_cpus do if cpu.apic != local_id {
		//16k stacks for everybody. I hope that's enough.
		APP_STACK_SIZE :: 0x4000
		app_stack, app_stack_ok := heap_reserve_static(APP_STACK_SIZE, 4096)
		assert(app_stack_ok)
		app_stack_end := uintptr(app_stack) + APP_STACK_SIZE
		cpu.stack = rawptr(app_stack_end)
	}

	// we don't have realtime values for the timestamp counter speed, or the apic's core crystal speed.
	// we can race them against the acpi's speed to estimate it.
	// This isn't perfect, but it seems accurate to about 1 part in 10,000
	{
		starting_crystal_count := max(u32)
		ending_crystal_count: u32
		configure_timer_interrupt(starting_crystal_count, .ONE_SHOT, TIMER_VECTOR)
		acpi_timer_0, _ := read_acpi_timer()
		tsc_0 := rdtsc()
		busy_wait_for_n_million_cycles(50)

		ending_crystal_count = u32(read_msr(APIC_TIMER_CURRENT_COUNT_REGISTER))
		acpi_timer_1, _ := read_acpi_timer()
		tsc_1 := rdtsc()
		stop_apic_timer(.ONE_SHOT)

		kprint(fmt.bprintfln(temp_buffer, "timers:\n\tacpi: %d->%d\n\ttsc: %d->%d\n\tcrystal: %d->%d", acpi_timer_0, acpi_timer_1, tsc_0, tsc_1, ending_crystal_count, starting_crystal_count))
		// math time yay
		acpi_timer_frequency := 3579545.0
		time_elapsed_s := f64((acpi_timer_1 - acpi_timer_0) & 0xffffff) / acpi_timer_frequency
		apic_crystal_frequency := f64(starting_crystal_count - ending_crystal_count) / time_elapsed_s
		tsc_frequency := f64(tsc_1 - tsc_0) / time_elapsed_s
		kprint(fmt.bprintfln(temp_buffer, "frequencies:\n\tacpi: %f\n\ttsc: %f\n\tcrystal: %f", 
			acpi_timer_frequency,
			tsc_frequency,
			apic_crystal_frequency
		))
		interrupt_globals.acpi_timer_frequency = int(acpi_timer_frequency + 0.5)
		interrupt_globals.tsc_frequency = int(tsc_frequency + 0.5)
		interrupt_globals.apic_crystal_frequency = int(apic_crystal_frequency + 0.5)
	}

	// we pass this info off to the cpus that are about to start by writing into their memory.
	intrinsics.atomic_store(cast(^rawptr)uintptr(cpus_list_addr), &interrupt_globals.startup_apic_and_cpus)
	intrinsics.atomic_store(cast(^rawptr)uintptr(entry_point_64_addr), cast(rawptr)ap_cpu_entry_point)
	intrinsics.atomic_thread_fence(.Seq_Cst)
	
	init_command := InterProcessorInterruptCommand{
		vector = 0,
		delivery_mode = .INIT,
		destination_mode_logical = false,
		level = .ASSERT,
		trigger_level = .EDGE,
		destination_shorthand = .ALL_EXCLUDING_SELF,
	}
	write_msr(APIC_INTERRUPT_COMMAND_REGISTER, cast(u64)init_command)
	kprint_exclusive("sent init cmd\n")
	busy_wait_for_n_million_cycles(50)

	sipi_command := InterProcessorInterruptCommand{
		vector = bootstrap_addr >> 12,
		delivery_mode = .STARTUP,
		destination_mode_logical = false,
		level = .ASSERT,
		trigger_level = .EDGE,
		destination_shorthand = .ALL_EXCLUDING_SELF,
	}
	write_msr(APIC_INTERRUPT_COMMAND_REGISTER, cast(u64)sipi_command)
	busy_wait_for_n_million_cycles(1)
	kprint_exclusive("sanity: ", (cast(^u32)uintptr(sanity_addr))^, "\n")
	
	enable_interrupts()
	self_ipi_command := InterProcessorInterruptCommand{
		vector = SELF_IPI_VECTOR
	}
	write_msr(APIC_SELF_IPI_REGISTER, cast(u64)self_ipi_command)
	write_msr(APIC_SELF_IPI_REGISTER, cast(u64)self_ipi_command)
	assert(interrupt_globals.self_ipi_test)
	
	// At this point the other cores are probably up and running. Let's rendezvous
	rendezvous_with_other_cores()
	configure_timer_interrupt(u32((interrupt_globals.apic_crystal_frequency + 500) / 1000), .PERIODIC, TIMER_VECTOR)
}

//assume we have a 5Ghz cpu, to wait for 1s is 5 billion cycles. 10ms is 50MM cycles
//200 microseconds is 1MM cycles.
busy_wait_for_n_million_cycles :: proc "contextless" (#any_int millions: u64) {
	target := rdtsc() + millions * 1_000_000 //if this overflows, lol
	for rdtsc() < target {
		pause()
	}
}

timer_interrupt_body :: proc "contextless" (user_stack, user_rip: uintptr, interrupted_user: bool, my_stack: uintptr) {
	cpu_index := get_cpu_index()
	if cpu_index == interrupt_globals.initial_cpu_index {
		intrinsics.atomic_add(&interrupt_globals.timer_ticks, 1)
		handle_mouse_kb_io()
	} else if interrupted_user {
		context = kernel_default_context
		//suspend me if my timer ran out?
		cpu_index := get_cpu_index()
		tss_descriptor := interrupt_globals.tss_descriptors[cpu_index]
		tss :^TSS64 = auto_cast (uintptr(tss_descriptor.base_upper << 32) | uintptr(tss_descriptor.segment.base_high << 24) | uintptr(tss_descriptor.segment.base_address_low))
		// this contains the register file and the stuff pushed onto the stack by iretq.
		register_file := my_stack
		register_file_end := uintptr(tss.rsp[0])
		assert(register_file + 0x400 == register_file_end)
		user_task_suspend(register_file)
		
	}
}

spurious_interrupt_entry :: proc "naked" () -> ! {
	interrupt_save_everything()
	write_msr(APIC_END_OF_INTERRUPT_REGISTER, 0)
	interrupt_restore_everything()
	iretq()
}

self_ipi_body :: proc "contextless" () {
	interrupt_globals.self_ipi_test = true
	kprint_exclusive("stop hitting yourself\n")
}

self_ipi_interrupt_entry :: proc "naked" () -> ! {
	interrupt_save_everything()
	self_ipi_body()
	write_msr(APIC_END_OF_INTERRUPT_REGISTER, 0)
	interrupt_restore_everything()
	iretq()
}

timer_interrupt_entry :: proc "naked" () -> ! {
	interrupt_save_everything()
	user_stack, user_rip, interrupted_user, my_stack := (asm () -> (user_stack: uintptr, user_rip: uintptr, interrupted_user: bool, my_stack: uintptr) [#volatile] {
		mov my_stack, %rsp
		mov user_rip, [%rbp + 120]
		mov %rax, [%rbp + 128]
		and %rax, 3
		test %rax, %rax
		setne interrupted_user
		mov user_stack, [%rbp + 144]
	})()
	timer_interrupt_body(user_stack, user_rip, interrupted_user, my_stack)
	write_msr(APIC_END_OF_INTERRUPT_REGISTER, 0)
	interrupt_restore_everything()
	iretq()
}

trap_interrupt_body :: proc "contextless" (rip: rawptr) -> ! {
	kprint_exclusive("Executed unexpected trap instruction at ", rip, "\n")
	hcf()
}

keyboard_interrupt_entry :: proc "naked" () -> ! {
	interrupt_save_everything()
	handle_mouse_kb_io()
	write_msr(APIC_END_OF_INTERRUPT_REGISTER, 0)
	interrupt_restore_everything()
	iretq()
}

trap_interrupt_entry:: proc "naked" () -> ! {
	interrupt_save_everything()
	get_rip :: asm () -> (rip: rawptr) [#volatile] {
		mov rip, [%rbp + 120]
	}
	trap_interrupt_body(get_rip())
	// interrupt_restore_everything()
}

ud_trap_interrupt_body :: proc "contextless" (rip: rawptr, cs, rflags: u64, stack_slot: uintptr) -> ! {
	if (cs & 3) == 3 {
		kprint_exclusive("Executed invalid opcode at ", rip, "\n",
			"\tCS = ", cs, "\n",
			"\tRFLAGS = ", rflags, "\n",
			"\tuser RSP = ", stack_slot, "\n")
	} else {
		kprint_exclusive("Executed invalid opcode at ", rip, "\n",
			"\tCS = ", cs, "\n",
			"\tRFLAGS = ", rflags, "\n",
			"\tno privilege-change RSP was saved\n")
	}
	hcf()
}

ud_trap_interrupt_entry :: proc "naked" () -> ! {
	interrupt_save_everything()
	rip, cs, rflags, stack_slot := (asm () -> (rip: rawptr, cs, rflags: u64, stack_slot: uintptr) [#volatile] {
		mov rip, [%rbp + 120]
		mov cs, [%rbp + 128]
		mov rflags, [%rbp + 136]
		mov stack_slot, [%rbp + 144]
	})()
	ud_trap_interrupt_body(rip, cs, rflags, stack_slot)
	// interrupt_restore_everything()
}

FakeFunctionAddr :: bit_field u64 {
	checksum: u8Hex | 8,
	function: u16 | 16,
	fake_function_magic: u8Hex | 8,
	reserved_one: u8 | 1,
	reserved_zero: u32 | 31,
}
page_fault_interrupt_body :: proc "contextless" (error_code: u64, fault_virtual_address: rawptr, register_file: ^TaskRegisterFile) {
	PageFaultErrorCode :: bit_field u64 {
		page_was_present: bool | 1,
		page_access_was_write: bool | 1,
		fault_was_in_user_mode: bool | 1,
		// activated either by page directory entries with invalid bits set, or when a physical address exceeds the max address supported by the CPU
		invalid_page_or_addr: bool | 1,
		instruction_fetch: bool | 1,
		protection_key_violation: bool | 1,
		shadow_stack: bool | 1,
	}
	error := transmute(PageFaultErrorCode)error_code
	// funny idea: allow the user mode program to simply "call" a kernel function by calling an address out of bounds of what the user can access
	faulting_rip := u64(register_file.rip)
	if error.fault_was_in_user_mode && error.instruction_fetch {
		fake_function := transmute(FakeFunctionAddr)faulting_rip
		if fake_function.reserved_zero == 0 && fake_function.reserved_one == 1 && fake_function.fake_function_magic == 0x4A {
			checksum_bytes := transmute([8]u8Hex)faulting_rip
			checksum :u8Hex= 0
			for ck in checksum_bytes {
				checksum ~= ck
			}
			if checksum == 0x99 {
				user_stack_pointer := register_file.rsp
				if valid_user_slice_explicit(user_stack_pointer, 8) && user_stack_pointer % 8 == 0 {
					return_address := (transmute(^u64)user_stack_pointer)^
					register_file.rip = return_address
					register_file.rsp += 8

					switch fake_function.function {
						case 0:
							arg_base := register_file.rdi
							arg_len := register_file.rsi
							str := ((transmute([^]u8)arg_base)[:arg_len])
							if valid_user_slice(str) {
								kprint(cast(string)str)
							} else {
								register_file.rax = u64(SysErrorCode.INVALID_RANGE)
							}
							return
						case:
							register_file.rax = u64(SysErrorCode.INVALID_OPCODE)
					}
				}
			}
		}
	}

	kprint_exclusive("page fault. attempting to handle\n")
	if (!error.fault_was_in_user_mode) && (!error.page_was_present) && (!kernel_heap_finalized) {
		// the fault might have been in a BIOS reserved address range that we simply hadn't mapped yet.
		// Loop through those and see if our guess is right. Assume for the moment that the address was intended to be physical.
		fault_was_on_bios_addr_range := false
		context = kernel_default_context
		fault_addr := uintptr(fault_virtual_address)
		for i := 0; address_range_table[i].recordSize > 0; i+=1 {
			if uintptr(address_range_table[i].addr) <= fault_addr && fault_addr < uintptr(address_range_table[i].addr) + uintptr(address_range_table[i].length) {
				fault_was_on_bios_addr_range = true
			}
		}
		assert(fault_was_on_bios_addr_range)
		identity_map_page(u64(fault_addr)>>12, .WRITE_BACK, allow_execute = false)
		return
	}
	kprint_exclusive("Page fault ", fault_virtual_address, "\n"+
		" page_was_present = ", error.page_was_present, "\n"+
		" page_access_was_write = ", error.page_access_was_write, "\n"+
		" fault_was_in_user_mode = ", error.fault_was_in_user_mode, "\n"+
		" invalid_page_or_addr = ", error.invalid_page_or_addr, "\n"+
		" instruction_fetch = ", error.instruction_fetch, "\n"+
		" protection_key_violation = ", error.protection_key_violation, "\n"+
		" shadow_stack = ", error.shadow_stack, "\n"+
		" error code = ", error_code, "\n"+
		" faulting rip = ", rawptr(uintptr(faulting_rip)), "\n"
	)
	debug_print_faulting_rip_location("#PF ", error_code, rawptr(uintptr(faulting_rip)))

	hcf()

	// page_as_it_is := locate_edge_page_table_entry_of_addr(addr)
	// kprint(fmt.bprintfln(temp_buffer, "%v", page_as_it_is))
}

page_fault_interrupt_entry :: proc "naked" () -> ! {
	(asm ()  [#volatile, #preserve %rax]{
		xchg [%rsp], %rax
		// this goes above and beyond red-zone. please don't interrupt me
		mov [%rsp - (1024 - 6*8 + 8)], %rax
		mov %rax, %cr2
		mov [%rsp - (1024 - 6*8 + 2*8)], %rax
		pop %rax
	})()
	interrupt_save_everything()
	error_code, fault_virtual_address, register_file:= (asm () -> (error_code: u64, fault_virtual_address: rawptr, register_file: ^TaskRegisterFile) [#volatile, #align_stack]{
		sub %rsp, 16
		pop fault_virtual_address
		pop error_code
		mov register_file, %rsp
	})()
	faulting_rip := register_file.rip
	page_fault_interrupt_body(error_code, fault_virtual_address, register_file)
	interrupt_restore_everything()
	iretq()
}

gp_interrupt_entry :: proc "naked" () -> ! {
	(asm ()  [#volatile, #preserve %rax, #align_stack]{
		push %rax
	})()
	interrupt_save_everything()
	error_code, faulting_rip := (asm () -> (error_code: u64, faulting_rip: rawptr) [#volatile, #preserve %rax]{
		mov error_code, [%rbp + 128]
		mov faulting_rip, [%rbp + 136]
	})()
	general_protection_fault_interrupt_body(error_code, faulting_rip)
	interrupt_restore_everything()
	(asm ()  [#volatile, #preserve %rax, #align_stack]{
		pop %rax
		add %rsp, 8
	})()
	iretq()
}

debug_print_faulting_rip_location :: proc "contextless" (prefix: string, error_code: u64, faulting_rip: rawptr) {
	faulting_rip_uintptr := uintptr(faulting_rip)
	for procedure, index in all_procs {
		if (index == len(all_procs) - 1) || (uintptr(procedure.address) <= faulting_rip_uintptr && faulting_rip_uintptr < uintptr(all_procs[index + 1].address)) {
			kprint_exclusive(prefix, "encountered. Error code ", error_code, " at addr ", faulting_rip, ", probably in: ", procedure.name, "\n")
			break
		}
	}
}

general_protection_fault_interrupt_body :: proc "contextless" (error_code: u64, faulting_rip: rawptr) {
	debug_print_faulting_rip_location("#GP ", error_code, faulting_rip)
	// I don't really know how to handle GP faults so, fuck it
	hcf()

}

debug_proc_hcf :: proc(prefix, message: string, loc: runtime.Source_Code_Location) -> ! {
	kprint_exclusive(prefix, " ", message, " in ", loc.procedure, " @ ", loc.file_path, ":", loc.line, ":", loc.column, "\n")
	hcf()
}

RFlags :: bit_set [enum {
	carry = 0,
	reserved_must_be_1 = 1,
	parity = 2,
	half_carry = 4,
	zero = 6,
	sign = 7,
	trap = 8,
	interrupt = 9,
	direction = 10,
	overflow = 11,
	// iopl is a 2 bit number representing the max privelege level that can run in and out instructions
	iopl_low = 12,
	iopl_high = 13,
	nested_task = 14,
	resume = 16,
	virtual_8086 = 17,
	alignment_check = 18,
	virtual_interrupt = 19,
	virtual_interrupt_pending = 20,
	cpuid_support = 21,
}; u64]

ap_cpu_entry_point :: proc "naked" () {
	// in case you're wondering, this breaks horribly if we leave out #volatile
	(asm () [#preserve %rax, #align_stack] {
		mov %rdi, %rax
		call ap_cpu_start
	})()
}

ap_cpu_start :: proc "contextless" (local_apic_id: u32) {
	// these doofuses are still using the bootstrap GDT that doesn't have a TSS segment.
	// busy_wait_for_n_million_cycles(1)
	load_gdt(&interrupt_globals.gdt_descriptor)
	cpu_index := get_cpu_index(local_apic_id)
	write_msr(IA32_TSC_AUX_MSR, u64(u32(cpu_index)))
	{
		context = {
			assertion_failure_proc = debug_proc_hcf
		}
		assert(get_cpu_index() == cpu_index)
	}
	load_task_register(u16(offset_of((GDT{}).tss) + 16 * uintptr(cpu_index)))
	interrupt_globals.IDT_DESC.size = u16(size_of(interrupt_globals.IDT) - 1)
	interrupt_globals.IDT_DESC.offset = rawptr(&interrupt_globals.IDT)
	// before this load_idt instruction, faults go completely unhandled.
	kprint_exclusive("I made it?\n")
	kprint_exclusive("#", local_apic_id, "\n")
	
	load_idt(&interrupt_globals.IDT_DESC)
	kprint("loaded the idt\n")
	rendezvous_with_other_cores()
	kprint("enabling interrupts\n")
	SPURIOUS_INTERRUPT_CONFIG :: bit_field u32 {
		vector: u8 | 8,
		apic_enabled: bool | 1,
		reserved: u8 | 3,
		broadcast_disable: bool | 1,
	}
	spurious := transmute(SPURIOUS_INTERRUPT_CONFIG)cast(u32)read_msr(APIC_SPURIOUS_INTERRUPT_VECTOR_REGISTER)
	spurious.apic_enabled = true
	spurious.vector = 0xff
	spurious.broadcast_disable = false
	write_msr(APIC_SPURIOUS_INTERRUPT_VECTOR_REGISTER, cast(u64)transmute(u32)spurious)
	enable_interrupts()
	configure_timer_interrupt(u32((interrupt_globals.apic_crystal_frequency + 500) / 1000), .PERIODIC, TIMER_VECTOR)

	// after this we're about ready to start taking tasks then drop privilege level to ring 3.
	// we'll lose our locals, but the stack can be reused by this core later.
	StarRegister :: struct {
		reserved: u32,
		// loads syscall_selectors[0] into CS and syscall_selectors[1] into SS
		syscall_selectors: u16,
		// loads sysret_selectors[2] into CS and sysret_selectors[1] into SS
		sysret_selectors: u16,
	}
	write_msr(IA32_STAR_MSR, transmute(u64)StarRegister{
		syscall_selectors = u16(offset_of((GDT{}).code64)),
		sysret_selectors = u16(offset_of((GDT{}).data32)) + 3,
	})
	write_msr(IA32_LSTAR_MSR, transmute(u64)syscall_entry)
	write_msr(IA32_SFMASK_MSR, transmute(u64)RFlags{
		.interrupt,
		.virtual_8086,
		.alignment_check,
		.direction,
		.trap,
	})

	// wait for the bootstrap core to finish its setup

	for !intrinsics.atomic_load(&interrupt_globals.ap_cores_released) {
		hlt()
	}
	if !((interrupt_globals.initial_cpu_index != 0 && cpu_index == 0) || (interrupt_globals.initial_cpu_index == 0 && cpu_index == 1)) {
		start_executing_task_queue(nil)
	}
	context = {
		allocator = kallocator_globals.kallocator,
		assertion_failure_proc = debug_proc_hcf
	}

	// we need to copy the root page table because other processes should not share the user's address space
	new_page_table_root := new(PageMapLevel4)
	mem.copy_non_overlapping(new_page_table_root, base_page_table_root, size_of(PageMapLevel4))
	kernel_page_root := swap_page_table_root(new_page_table_root)
	

	// this is fucking stupid: I don't know if odin or the linker is to blame, but these are defined as addresses loaded into memory in .rodata.
	// taking the address here SHOULD give me a pointer into rodata, but IT DOESNT! It gives me the actual value that is in memory there???
	start_of_user_text := uintptr(&_usermode_text_section_start)
	start_of_user_data := uintptr(&_usermode_data_section_start)
	start_of_kernel_rodata := uintptr(&_rodata_section_start)
	// we'll map the user's address space above 4GB where we're past all the MMIO stuff.
	user_text_addr :uintptr= MIN_USERMODE_ADDRESS
	user_text_len := start_of_user_data - start_of_user_text
	user_data_addr := user_text_addr + user_text_len
	user_data_len := start_of_kernel_rodata - start_of_user_data
	
	for text_offset :uintptr= 0; text_offset < user_text_len; text_offset+=4096 {
		new_physical_page, new_page_ok := alloc_single_page()
		assert(new_page_ok)
		new_page := user_text_addr + text_offset
		page_entry, success, existed := insert_new_page(user_text_addr + text_offset, uintptr(new_physical_page), .WRITE_BACK, allow_user_access = true, allow_execute = true)
		// now that this page exists in our tables, it should be fine to copy to it.
		mem.copy_non_overlapping(rawptr(new_page), rawptr(start_of_user_text + text_offset), 4096)
		page_entry.allow_write = false
		page_entry.execute_disable = false
		flush_tlb(rawptr(new_page))
		assert(success)
		assert(!existed)
	}
	
	for data_offset :uintptr= 0; data_offset < user_data_len; data_offset+=4096 {
		new_physical_page, new_page_ok := alloc_single_page()
		assert(new_page_ok)
		new_page := user_data_addr + data_offset
		page_entry, success, existed := insert_new_page(user_data_addr + data_offset, uintptr(new_physical_page), .WRITE_BACK, allow_user_access = true, allow_execute = true)
		assert(success)
		assert(!existed)
		// now that this page exists in our tables, it should be fine to copy to it.
		mem.copy_non_overlapping(rawptr(new_page), rawptr(start_of_user_data + data_offset), 4096)
		page_entry.execute_disable = true
		flush_tlb(rawptr(new_page))
	}
	// let's give the user a 16K stack that can grow up to 1M.
	user_stack_start := user_text_addr + user_text_len + user_data_len + (1<<20) - (1<<14)
	user_stack_end := user_stack_start + (1<<14)
	for stack_page := user_stack_start; stack_page < user_stack_end; stack_page += 4096 {
		new_physical_page, new_page_ok := alloc_single_page()
		assert(new_page_ok)
		page_entry, success, existed := insert_new_page(stack_page, uintptr(new_physical_page), .WRITE_BACK, allow_user_access = true, allow_execute = true)
		assert(success)
		assert(!existed)
		page_entry.execute_disable = true
		flush_tlb(rawptr(stack_page))
	}
	mem.zero(rawptr(user_stack_start), (1<<14))

	entry_point_offset := uintptr(rawptr(usermode_entry)) - start_of_user_text
	command_page_physical, command_page_ok := alloc_single_page()
	command_page_virtual := user_stack_end + 4096
	assert(command_page_ok)
	command_page_entry, success, existed := insert_new_page(command_page_virtual, uintptr(command_page_physical), .WRITE_BACK, allow_user_access = true, allow_execute = true)
	assert(success)
	assert(!existed)
	command_page_entry.execute_disable = true
	flush_tlb(rawptr(command_page_virtual))
	mem.zero(rawptr(command_page_virtual), 4096)
	new_task := new(UserTask)
	new_task.user_commandpage.value = command_page_virtual
	new_task.page_table_base = new_page_table_root
	interrupt_globals.per_core_info[get_cpu_index()].current_task = new_task

	sysret_hatch(entry_point_offset + user_text_addr, transmute(u64)USERMODE_FLAGS, user_stack_end, command_page_virtual)
}

rendezvous_with_other_cores :: proc "contextless" () {
	// let's just set this up since we have the chance. Turn on MONITOR FSM
	IA32_MISC_ENABLE :: 0x000001A0
	kprint_exclusive("enabling misc\n")
	write_msr(IA32_MISC_ENABLE, read_msr(IA32_MISC_ENABLE) | (1 << 18))
	kprint_exclusive("now waiting\n")
	intrinsics.atomic_add(&interrupt_globals.core_count_rendezvous, 1)
	for intrinsics.atomic_load(&interrupt_globals.core_count_rendezvous) < interrupt_globals.num_cpus {
		pause()
	}
}

get_cpu_index :: proc {
	get_cpu_index_from_apic_id,
	get_cpu_index_without_id
}

get_cpu_index_from_apic_id :: proc "contextless" (local_apic_id: u32) -> int {
	for apic, index in interrupt_globals.startup_apic_and_cpus {
		if apic.apic == local_apic_id {
			return index
		}
	}
	// actually panic though
	kprint_exclusive("unable to get cpu index\n")
	hcf()
}

get_cpu_index_without_id :: proc "contextless" () -> int {
	timestamp, id := rdtscp()
	return int(id)
}

ACPI_TimerMode :: enum u8 {
	ONE_SHOT = 0,
	PERIODIC = 1,
	TSC_DEADLINE = 2,
}
ACPI_TimerWrite :: bit_field u64 {
	vector: u8 | 8,
	reserved_0: u8 | 4,
	delivery_status: bool | 1,
	reserved_1: u8 | 3,
	masked: bool | 1,
	timer_mode: ACPI_TimerMode | 2,
}

stop_apic_timer :: proc "contextless" (mode: ACPI_TimerMode) {
	write_msr(APIC_TIMER_INITIAL_COUNT_REGISTER, 0)
}

configure_timer_interrupt :: proc "contextless" (period: u32, mode: ACPI_TimerMode, vector: u8) {
	period := u64(period)
	timer: ACPI_TimerWrite = {
		vector = vector,
		masked = false,
		timer_mode = mode
	}
	write_msr(APIC_LVT_TIMER_REGISTER, cast(u64)timer)
	write_msr(APIC_TIMER_INITIAL_COUNT_REGISTER, period)
}

map_timer_block :: proc "contextless" () -> (mapped: bool) {
	if interrupt_globals.rsdp == nil {
		return
	}
	if interrupt_globals.fadt == nil {
		return
	}
	if interrupt_globals.fadt.pm_timer_length != 4 {
		return
	}
	if interrupt_globals.fadt.x_pm_timer_block.address == 0 {
		return
	}
	if interrupt_globals.rsdp.revision >= 2 && interrupt_globals.fadt.x_pm_timer_block.address != 0 && interrupt_globals.fadt.x_pm_timer_block.address_space == .SYSTEM_MEMORY {
		identity_map_page(interrupt_globals.fadt.x_pm_timer_block.address >> 12, .UNCACHEABLE, allow_execute = false)
		return true
	}
	return false
}

read_acpi_timer :: proc "contextless" () -> (timestamp: u32, success:bool) {
	if interrupt_globals.rsdp == nil {
		return
	}
	if interrupt_globals.fadt == nil {
		return
	}
	if interrupt_globals.fadt.pm_timer_length != 4 {
		return
	}
	if interrupt_globals.rsdp.revision >= 2 && interrupt_globals.fadt.x_pm_timer_block.address != 0 && interrupt_globals.fadt.x_pm_timer_block.address_space == .SYSTEM_IO {
		return in_dword(u16(interrupt_globals.fadt.x_pm_timer_block.address)), true
	}
	if interrupt_globals.rsdp.revision >= 2 && interrupt_globals.fadt.x_pm_timer_block.address != 0 {
		addr := cast(^u32)uintptr(interrupt_globals.fadt.x_pm_timer_block.address)
		return addr^, true
	} else {
		if interrupt_globals.fadt.pm_timer_block > u32(max(u16)) do return 0, false
		return in_dword(u16(interrupt_globals.fadt.pm_timer_block)), true
	}

}

foreign {
	@(link_name="_usermode_text_start_value")
	_usermode_text_section_start: rawptr
	@(link_name="_usermode_data_start_value")
	_usermode_data_section_start: rawptr
	@(link_name="_rodata_start_value")
	_rodata_section_start: rawptr
}

//unexpected exceptions
div_by_zero_interrupt_entry :: proc "naked" () -> ! {
	div_by_zero_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #DE", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	div_by_zero_interrupt_body(error)
}
debug_interrupt_entry :: proc "naked" () -> ! {
	debug_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #DB", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	debug_interrupt_body(error)
}
nmi_interrupt_entry :: proc "naked" () -> ! {
	nmi_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #NMI", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	nmi_interrupt_body(error)
}
overflow_interrupt_entry :: proc "naked" () -> ! {
	overflow_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #OF", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	overflow_interrupt_body(error)
}
bound_range_interrupt_entry :: proc "naked" () -> ! {
	bound_range_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #BR", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	bound_range_interrupt_body(error)
}
nm_interrupt_entry :: proc "naked" () -> ! {
	nm_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #NM", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	nm_interrupt_body(error)
}
df_interrupt_entry :: proc "naked" () -> ! {
	df_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #DF", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	df_interrupt_body(error)
}
ts_interrupt_entry :: proc "naked" () -> ! {
	ts_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #TS", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	ts_interrupt_body(error)
}
np_interrupt_entry :: proc "naked" () -> ! {
	np_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #NP", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	np_interrupt_body(error)
}
ss_interrupt_entry :: proc "naked" () -> ! {
	ss_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #SS", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	ss_interrupt_body(error)
}
mf_interrupt_entry :: proc "naked" () -> ! {
	mf_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #MF", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	mf_interrupt_body(error)
}
ac_interrupt_entry :: proc "naked" () -> ! {
	ac_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #AC", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	ac_interrupt_body(error)
}
mc_interrupt_entry :: proc "naked" () -> ! {
	mc_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #MC", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	mc_interrupt_body(error)
}
xm_interrupt_entry :: proc "naked" () -> ! {
	xm_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #XM", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	xm_interrupt_body(error)
}
ve_interrupt_entry :: proc "naked" () -> ! {
	ve_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #VE", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	ve_interrupt_body(error)
}
cp_interrupt_entry :: proc "naked" () -> ! {
	cp_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #CP", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	cp_interrupt_body(error)
}
hv_interrupt_entry :: proc "naked" () -> ! {
	hv_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #HV", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		xor %rax, %rax
	})()
	hv_interrupt_body(error)
}
vc_interrupt_entry :: proc "naked" () -> ! {
	vc_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #VC", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	vc_interrupt_body(error)
}
sx_interrupt_entry :: proc "naked" () -> ! {
	sx_interrupt_body :: proc "contextless" (error_code: u64) -> ! {
		kprint("unexpected_exception: #SX", error_code)
		hcf()
	}
	error := (asm() -> (error: u64) [error = %rax] {
		pop %rax
	})()
	sx_interrupt_body(error)
}