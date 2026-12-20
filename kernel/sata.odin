package kernel

import "base:intrinsics"
// the sata driver in sataloader.asm is entirely vibe coded and I don't really trust it to do anything more than load the kernel. I'll put my ACTUAL sata implementation here an maybe call it instead of using sataloader at some point in the future
CONFIG_ADDRESS :: 0xCF8
CONFIG_DATA :: 0xCFC

PciCommand :: bit_field u16 {
	io_space: bool | 1,
	memory_space: bool | 1,
	bus_master: bool | 1,
	special_cycles: bool | 1,
	memory_write_and_invalidate: bool | 1,
	vga_palette_snoop: bool | 1,
	parity_error_response: bool | 1,
	reserved0: bool | 1,
	serr_enable: bool | 1,
	fast_back_to_back_enable: bool | 1,
	interrupt_disable: bool | 1,
}

PciStatus :: bit_field u16 {
	reserved: u8 | 3,
	interrupt_status: bool | 1,
	capabilities_list: bool | 1,
	_66mhz_capable: bool | 1,
	reserved0: bool | 1,
	fast_back_to_back_capable: bool | 1,
	master_data_parity_error: bool | 1,
	devsel_timing: u8 | 2,
	signaled_target_abort: bool | 1,
	received_target_abort: bool | 1,
	received_master_abort: bool | 1,
	signaled_system_error: bool | 1,
	detected_parity_error: bool | 1,
}

FisType :: enum {
	REG_H2D	= 0x27,	// Register FIS - host to device
	REG_D2H	= 0x34,	// Register FIS - device to host
	DMA_ACT	= 0x39,	// DMA activate FIS - device to host
	DMA_SETUP	= 0x41,	// DMA setup FIS - bidirectional
	DATA		= 0x46,	// Data FIS - bidirectional
	BIST		= 0x58,	// BIST activate FIS - bidirectional
	PIO_SETUP	= 0x5F,	// PIO setup FIS - device to host
	DEV_BITS	= 0xA1,	// Set device bits FIS - device to host
}

PciAddress :: bit_field u32 {
	offset: u8 | 8, // the low 2 bits of offset must be 0.
	function: u8 | 3,
	device_number: u8 | 5,
	bus_number: u16 | 8,
	reserved: u8 | 7,
	enable: bool | 1,
}


PCIHeaderOffset4 :: struct {
	command: PciCommand,
	status: PciStatus,
}

PCIHeaderOffset8 :: struct {
	revision_id, prog_if, subclass, class_code: u8
}

PCIHeaderOffsetC :: struct {
	cache_line_size, latency_timer, header_type, bist: u8
}

SataSignature :: enum u32 {
	SATA_SIG_ATA = 0x00000101, // SATA drive
	SATA_SIG_ATAPI = 0xEB140101, // SATAPI drive
	SATA_SIG_SEMB = 0xC33C0101, // Enclosure management bridge
	SATA_SIG_PM = 0x96690101, // Port multiplier	
}

SataPortCommandLevel :: enum u8 {
	IDLE = 0,
	ACTIVE = 1,
	PARTIAL = 2,
	SLUMBER = 6,
	DEVSLEEP = 8,
}
SataCommandAndStatus :: bit_field u32 {
	start: bool | 1,
	spin_up: bool | 1,
	power_on: bool | 1,
	command_list_override: bool | 1,
	fis_receive_enable: bool | 1,
	reserved: u8 | 3,
	current_command_slot: u8 | 5,
	mechanical_presence_switch_state: bool | 1,
	fis_receive_running: bool | 1,
	command_list_running: bool | 1,
	cold_presence_state: bool | 1,
	port_multiplier_attached: bool | 1,
	hot_plug_capable_port: bool | 1,
	mechanical_presence_switch_attached_to_port: bool | 1,
	cold_presence_detection: bool | 1,
	external_stat_port: bool | 1,
	fis_based_switching_capable_port: bool | 1,
	automatic_partial_to_slumber_transitions_enabled: bool | 1,
	// something to do with LEDs?
	device_is_atapi: bool | 1,
	drive_led_on_atapi_enable: bool | 1,
	aggressive_link_power_management_enable: bool | 1,
	aggressibe_slumber_partial: bool | 1,
	interface_communication_control : SataPortCommandLevel | 4,
}
SataStatus :: bit_field u32 {
	det: u32 | 4,
	spd: u32 | 4,
	ipm: u32 | 4,		
}
SataError :: bit_field u32 {
	recovered_data_integrity: bool | 1,
	recovered_communications: bool | 1,
	reserved: u32 | 6,
	data_integrity_error: bool | 1,
	persistent_data_communications_error: bool | 1,
	protocol_error: bool | 1,
	internal_error: bool | 1,
	reserved0: u32 | 4,
	diag_n: bool | 1,
	diag_i: bool | 1,
	diag_w: bool | 1,
	diag_b: bool | 1,
	diag_d: bool | 1,
	diag_c: bool | 1,
	diag_h: bool | 1,
	diag_s: bool | 1,
	diag_t: bool | 1,
	diag_f: bool | 1,
	diag_x: bool | 1,
}
HBA_PortInterruptFlags :: bit_field u32 {
	device_to_host_register_fis: bool | 1,
	pio_setup_fis: bool | 1,
	dma_setup_fis: bool | 1,
	set_device_bits_bis: bool | 1,
	unknown_fis: bool | 1,
	descriptor_processed: bool | 1,
	port_connect_change_status: bool | 1,
	device_mechanical_presence_status: bool | 1,
	reserved: u32 | 14,
	phyrdy_change_status: bool | 1,
	incorrect_port_multiplier_status: bool | 1,
	overflow_status: bool | 1,
	reserved1: bool | 1,
	interface_non_fatal_error_status: bool | 1,
	interface_fatal_error_status: bool | 1,
	host_bus_data_error_status: bool | 1,
	host_bus_fatal_error_status: bool | 1,
	task_file_error_status: bool | 1,
	cold_port_detect_status: bool | 1,
}
HBA_Port :: struct {
	clb: rawptr,		// 0x00, command list base address, 1K-byte aligned
	/*clbu: u32,*/		// 0x04, command list base address upper 32 bits
	fb: rawptr,		// 0x08, FIS base address, 256-byte aligned
	/*fbu: u32,*/		// 0x0C, FIS base address upper 32 bits
	is: HBA_PortInterruptFlags,		// 0x10, interrupt status. Write 1s to clear the bits
	ie: HBA_PortInterruptFlags,		// 0x14, interrupt enable
	cmd: SataCommandAndStatus,		// 0x18, command and status
	rsv0: u32,		// 0x1C, Reserved
	tfd: u32,		// 0x20, task file data
	sig: SataSignature,		// 0x24, signature
	ssts: SataStatus,		// 0x28, SATA status (SCR0:SStatus)
	sctl: u32,		// 0x2C, SATA control (SCR2:SControl)
	serr: SataError,		// 0x30, SATA error (SCR1:SError)
	sact: u32,		// 0x34, SATA active (SCR3:SActive)
	ci: u32,		// 0x38, command issue
	sntf: u32,		// 0x3C, SATA notification (SCR4:SNotification)
	fbs: u32,		// 0x40, FIS-based switch control
	rsv1: [11]u32,	// 0x44 ~ 0x6F, Reserved
	vendor: [4]u32,	// 0x70 ~ 0x7F, vendor specific
}

HBA_Cap :: bit_field u32 {
	NP: u32  | 5,
	SXS: bool | 1,
	EMS: bool | 1,
	CCCS: bool | 1,
	NCS: u32  | 5,
	PSC: bool | 1,
	SSC: bool | 1,
	PMD: bool | 1,
	FBSS: bool | 1,
	SPM: bool | 1,
	SAM: bool | 1,
	RESERVED: bool | 1,
	ISS: u32  | 4,
	SCLO: bool | 1,
	SAL: bool | 1,
	SALP: bool | 1,
	SSS: bool | 1,
	SMPS: bool | 1,
	SSNTF: bool | 1,
	SNCQ: bool | 1,
	S64A: bool | 1,
}
// read only
HBA_Cap2 :: bit_field u32 {
	bios_handoff: bool | 1,
	nvmp: bool | 1, // NVMHCI
	automatic_partial_slumber_transitions: bool | 1,
	supports_device_sleep: bool | 1,
	supports_aggressive_device_sleep_management: bool | 1,
	devsleep_entrance_from_slumber_only: bool | 1,
}

HBA_BOHC :: bit_field u32 {
	bios_owned_semaphore: bool | 1,
	os_owned_semaphore: bool | 1,
	smi_on_os_ownership_change_enable: bool | 1,
	os_ownership_change: bool | 1,
	bios_busy: bool | 1,
}

HBA_Memory :: struct {
	// 0x00 - 0x2B, Generic Host Control
	cap: HBA_Cap,		// 0x00, Host capability
	global_hba_control: bit_field u32 {
		reset: bool | 1,
		interrupt_enable: bool | 1,
		revert_to_single_message: bool | 1,
		reserved: uint | 28,
		ahci_enable: bool | 1,
	},		// 0x04, Global host control
	is: u32,		// 0x08, Interrupt status
	pi: u32,		// 0x0C, Port implemented
	vs: u32,		// 0x10, Version
	ccc_ctl: u32,	// 0x14, Command completion coalescing control
	ccc_pts: u32,	// 0x18, Command completion coalescing ports
	em_loc: u32,		// 0x1C, Enclosure management location
	em_ctl: u32,		// 0x20, Enclosure management control
	cap2: HBA_Cap2,		// 0x24, Host capabilities extended
	bohc: HBA_BOHC,		// 0x28, BIOS/OS handoff control and status

	// 0x2C - 0x9F, Reserved
	rsv: [0xA0-0x2C]u8,

	// 0xA0 - 0xFF, Vendor specific registers
	vendor: [0x100-0xA0]u8,

	// 0x100 - 0x10FF, Port control registers
	ports: [32]HBA_Port,	// 1 ~ 32
}

HBA_CommandHeader :: bit_field [32]u8 {
	// DW0
	cfl: u8 |5,		// Command FIS length in DWORDS, 2 ~ 16
	a: u8 |1,		// ATAPI
	w: u8 |1,		// Write, 1: H2D, 0: D2H
	p: u8 |1,		// Prefetchable
	r: u8 | 1,		// Reset
	b: u8 | 1,		// BIST
	c: u8 | 1,		// Clear busy upon R_OK
	rsv0: u8 | 1,		// Reserved
	pmp: u8 | 4,		// Port multiplier port
	prdtl: u16 | 16,		// Physical region descriptor table length in entries
	// DW1
	prdbc: u32 | 32,		// Physical region descriptor byte count transferred
	// DW2, 3
	ctba: uintptr | 64,		// Command table descriptor base address
	// ctbau: u32 | 32,		// Command table descriptor base address upper 32 bits
	// DW4 - 7
	rsv1: u32 | 32,	// Reserved
	rsv2: u32 | 32,	// Reserved
	rsv3: u32 | 32,	// Reserved
	rsv4: u32 | 32,	// Reserved
}

HBA_PRDT_Entry :: struct {
	dba: uintptr,
	// dbau: u32,
	rsv: u32,
	dbc: u32,
}

HBA_CommandTable :: struct {
	cfis: [64]u8,
	acmd: [16]u8,
	rsv: [48]u8,
	prdt: HBA_PRDT_Entry,
}

FIS_Register_H2D :: struct {
	fis_type, pmport, command, featurel: u8,
	lba0, lba1, lba2, device: u8,
	lba3, lba4, lba5, featureh: u8,
	countl, counth, icc, control: u8,
	rsv: [4]u8,
}

Sata_State :: struct {
	port: ^HBA_Port,
	command_list: []HBA_CommandHeader,
	command_tables: rawptr,
	dma_buffer: []u8,
	dma_buffer_size: int,
	initialized: bool,
}

SATA_COMMAND_TABLES_OFFSET :: 0x600
SATA_COMMAND_TABLE_STRIDE :: 0x100
SATA_DMA_BUFFER_OFFSET :: 0x2600
SATA_COMMAND_TIMEOUT :: 10000000
SATA_READ_DMA_EXT :: 0x25
SATA_WRITE_DMA_EXT :: 0x35
SATA_PXIS_TFES :: u32(1) << 30
SATA_ATA_BUSY_DRQ :: 0x88
CLEAR_PORT_INTERRUPT_STATUSES :: HBA_PortInterruptFlags{
	device_to_host_register_fis = true,
	pio_setup_fis = true,
	dma_setup_fis = true,
	set_device_bits_bis = true,
	unknown_fis = true,
	descriptor_processed = true,
	port_connect_change_status = true,
	device_mechanical_presence_status = true,
	phyrdy_change_status = true,
	incorrect_port_multiplier_status = true,
	overflow_status = true,
	interface_non_fatal_error_status = true,
	interface_fatal_error_status = true,
	host_bus_data_error_status = true,
	host_bus_fatal_error_status = true,
	task_file_error_status = true,
	cold_port_detect_status = true,
}

read_pci :: proc(addr: PciAddress) -> (value: u32) {
	out_dword(CONFIG_ADDRESS, transmute(u32)addr)
	value = in_dword(CONFIG_DATA)
	return value
}

sata_wait_u32_mask :: proc(value: ^u32, mask, expected: u32) -> bool {
	for spin: u32 = 0; spin < SATA_COMMAND_TIMEOUT; spin += 1 {
		if (value^ & mask) == expected do return true
		pause()
	}
	return (value^ & mask) == expected
}

sata_globals : struct {
	sata_controller: Maybe(PciAddress),
	sata_state: Sata_State,
}

AppLevelSataError :: enum {
	OK,
	INVALID_INPUT,
	NO_SATA_DEVICE_INITIALIZED,
	IO_ERROR,
	TIMEOUT,
}

write_pci :: proc(addr: PciAddress, value: u32) {
	out_dword(CONFIG_ADDRESS, transmute(u32)addr)
	out_dword(CONFIG_DATA, value)
}

sata_init :: proc () {
	_, sata_device_exists := sata_globals.sata_controller.(PciAddress)
	if sata_device_exists do return
	for device_number: u8 = 0; device_number < 32; device_number += 1 {
		for bus_number: u16 = 0; bus_number < 256; bus_number += 1 {
			for function: u8 = 0; function < 8; function += 1 {
				addr := PciAddress{
					bus_number = bus_number,
					device_number = device_number,
					function = function,
					enable = true,
					offset = 8,
				}
				data := read_pci(addr)
				if data == max(u32) do continue

				header_offset_8 := transmute(PCIHeaderOffset8)data
				// SATA controller with AHCI 1.0 interface
				if header_offset_8.class_code == 1 && header_offset_8.subclass == 6 && header_offset_8.prog_if == 1 {
					kprintfln_exclusive("pci at %d:%d:%d returned %v", device_number, bus_number, function, header_offset_8)
				} else {
					// there's other stuff like vga and ethernet, but we're not doing that yet.
					continue
				}
				addr.offset = 0xC
				header_offset_c := transmute(PCIHeaderOffsetC)read_pci(addr)
				header_type := header_offset_c.header_type & 0x7f
				kprintfln_exclusive("pci header type is %v", header_type)
				// not supporting bridges yet.
				if header_type != 0 do continue

				addr.offset = 0x04
				command_and_status := transmute(PCIHeaderOffset4)read_pci(addr)
				command_and_status.status = {}
				command_and_status.command.memory_space = true
				command_and_status.command.bus_master = true
				write_pci(addr, transmute(u32)command_and_status)
				
				addr.offset = 0x24
				bar5 := read_pci(addr)
				if bar5 == 0xFFFFFFFF || (bar5 & 1) != 0 || bar5 == 0 do continue
				kprintfln_exclusive("abar = %p", rawptr(uintptr(bar5)))
				// I would map it as uncacheable, but bootstrap part 2 does this for me.
				// identity_map_page(u64(bar5 >> 12), .UNCACHEABLE, false, true, false)
				flush_tlb(rawptr(uintptr(u64(bar5 >> 12) << 12)))
				abar := cast(^HBA_Memory)uintptr(bar5)

				if abar.cap2.bios_handoff {
					bohc := abar.bohc
					bohc.smi_on_os_ownership_change_enable = true
					bohc.os_owned_semaphore = true
					intrinsics.atomic_store(&abar.bohc, bohc)
					change_of_ownership_accepted: {
						for spin in 0..<SATA_COMMAND_TIMEOUT {
							bohc = intrinsics.atomic_load(&abar.bohc)
							if !bohc.bios_owned_semaphore {
								break change_of_ownership_accepted
							}
							pause()
						}
						// bios never transferred ownership
						continue
					}
				}
				global_hba_control := abar.global_hba_control
				global_hba_control.ahci_enable = true
				global_hba_control.interrupt_enable = false
				intrinsics.atomic_store(&abar.global_hba_control, global_hba_control)
				pi := abar.pi
				port_number: u32
				found_port: bool
				for pi != 0 {
					pn := intrinsics.count_trailing_zeros(pi)
					port := &abar.ports[pn]
					port_attached := port.ssts.det == 0x03
					if port_attached {
						signature := port.sig
						if signature == .SATA_SIG_ATA {
							found_port = true
							port_number = pn
							break
						}
						kprintfln_exclusive("signature = %v. cmd&status = %v", signature, port.cmd)
					}
					pi &= pi - 1
				}
				if !found_port do continue
				port := &abar.ports[port_number]
				port.ie = HBA_PortInterruptFlags{}

				bit_field_set_then_poll(&port.cmd, "interface_communication_control", SataPortCommandLevel.ACTIVE, &port.cmd, "interface_communication_control", SataPortCommandLevel.IDLE) or_continue
				activate_interface: {
					for i in 0..<SATA_COMMAND_TIMEOUT {
						if intrinsics.atomic_load(&port.ssts).ipm == 1 {
							break activate_interface
						} else {
							pause()
						}
					}
					continue
				}
				bit_field_set_then_poll(&port.cmd, "start", false, &port.cmd, "command_list_running", false)
				bit_field_set_then_poll(&port.cmd, "fis_receive_enable", false, &port.cmd, "fis_receive_running", false)
				//Some bits in this system are write 1 to clear. the `is` bits are either read only, or write 1 to clear.
				port.is = CLEAR_PORT_INTERRUPT_STATUSES
				port.serr = transmute(SataError)u32(0xFFFFFFFF)

				// volatile_superpage is mapped uncacheable and provides the contiguous DMA region.
				superpage_slice := volatile_superpage.bytes[:]
				base := uintptr(raw_data(superpage_slice))
				superpage_size := uintptr(len(superpage_slice))
				// whether this DMA supports 64 bit addresses. The base superpage always lies inside the 32 bit region, but if we decide to start DMA transfers to other buffers, this might need to be checked.
				// if !abar.cap.S64A && u64(base) + u64(superpage_size) - 1 > 0xFFFFFFFF do continue

				memfill_u8(rawptr(base), 0, SATA_DMA_BUFFER_OFFSET)

				// Memory layout
				// Command tables must be algined to 0x80
				// @0x0000 32 x 32 command headers (1024 bytes)
				// @0x0400 fis receive (512 bytes)
				// @0x0600 Command tables 256 bytes each x 32 = 8192 = 0x2000 bytes.
				// @0x2600 DMA region
				// @0x4000 END

				port.clb = rawptr(base)
				port.fb = rawptr(base + 0x400)
				command_list := (cast([^]HBA_CommandHeader)base)[:abar.cap.NCS + 1]
				command_tables := rawptr(base + SATA_COMMAND_TABLES_OFFSET)
				dma_buffer := (cast([^]u8)(base + SATA_DMA_BUFFER_OFFSET))[:0x4000 - SATA_DMA_BUFFER_OFFSET]
				for &command, slot in command_list {
					table_address := base + SATA_COMMAND_TABLES_OFFSET + uintptr(slot) * SATA_COMMAND_TABLE_STRIDE
					command.ctba =table_address
				}

				port.cmd.fis_receive_enable = true
				intrinsics.atomic_thread_fence(.Release)
				if !sata_wait_port_bits(port, u32(1) << 14, u32(1) << 14) do continue
				port.cmd.start = true
				intrinsics.atomic_thread_fence(.Release)
				if !sata_wait_port_bits(port, u32(1) << 15, u32(1) << 15) do continue

				addr.offset = 0
				sata_globals.sata_state = Sata_State{
					port = port,
					command_list = command_list,
					command_tables = command_tables,
					dma_buffer = dma_buffer,
					dma_buffer_size = int(superpage_size) - SATA_DMA_BUFFER_OFFSET,
					initialized = true,
				}
				sata_globals.sata_controller = addr
				kprintfln_exclusive("initialized SATA port %d with %d command slots", port_number, len(command_list))
				return
			}
		}
	}
}


sata_wait_port_bits :: proc(port: ^HBA_Port, mask, expected: u32) -> bool {
	for spin: u32 = 0; spin < SATA_COMMAND_TIMEOUT; spin += 1 {
		if (transmute(u32)port.cmd & mask) == expected do return true
		pause()
	}
	return (transmute(u32)port.cmd & mask) == expected
}
/*
sata_transfer :: proc(sector: int, data: []u8, is_write: bool) -> (success: AppLevelSataError) {
	if len(data) % 512 != 0 do return .INVALID_INPUT
	if uintptr(raw_data(data)) % 512 != 0 do return .INVALID_INPUT
	if sector < 0 do return .INVALID_INPUT
	if !sata_globals.sata_state.initialized do return .NO_SATA_DEVICE_INITIALIZED
	if len(data) == 0 do return .OK

	first_lba := u64(sector)
	sector_count := u64(len(data) / 512)
	max_lba := u64(1) << 48
	if first_lba >= max_lba || sector_count > max_lba - first_lba do return .INVALID_INPUT

	state := &sata_globals.sata_state
	port := state.port
	dma_bytes_per_command := state.dma_buffer_size / 512 * 512
	if dma_bytes_per_command < 512 do return .IO_ERROR
	dma := cast([^]u8)state.dma_buffer

	transferred_bytes := 0
	current_lba := first_lba
	remaining_sectors := sector_count
	for remaining_sectors > 0 {
		chunk_sectors := u64(dma_bytes_per_command / 512)
		if chunk_sectors > remaining_sectors do chunk_sectors = remaining_sectors
		if chunk_sectors > 0xFFFF do chunk_sectors = 0xFFFF
		chunk_bytes := int(chunk_sectors * 512)

		if is_write {
			copy(dma[:chunk_bytes], data[transferred_bytes:transferred_bytes+chunk_bytes])
		}

		if !sata_wait_u32_mask(&port.tfd, SATA_ATA_BUSY_DRQ, 0) do return .TIMEOUT

		occupied_slots := port.sact | port.ci
		slot: u32
		found_slot := false
		for candidate: u32 = 0; candidate < state.command_slots; candidate += 1 {
			mask := u32(1) << candidate
			if occupied_slots & mask == 0 {
				slot = candidate
				found_slot = true
				break
			}
		}
		if !found_slot do return .IO_ERROR

		command_table_address := uintptr(state.command_tables) + uintptr(slot) * SATA_COMMAND_TABLE_STRIDE
		table := cast(^HBA_CommandTable)command_table_address
		table^ = HBA_CommandTable{}

		dma_address := uintptr(state.dma_buffer)
		table.prdt.dba = u32(dma_address & 0xFFFFFFFF)
		table.prdt.dbau = u32(u64(dma_address) >> 32)
		table.prdt.dbc = u32(chunk_bytes - 1) | (u32(1) << 31)

		header := &state.command_list[slot]
		header^ = HBA_CommandHeader{}
		header.cfl = 5
		header.prdtl = 1
		header.ctba = u32(command_table_address & 0xFFFFFFFF)
		header.ctbau = u32(u64(command_table_address) >> 32)
		if is_write do header.w = 1

		fis := cast(^FIS_Register_H2D)rawptr(uintptr(table))
		fis^ = FIS_Register_H2D{
			fis_type = u8(FisType.REG_H2D),
			pmport = 1 << 7,
			command = SATA_READ_DMA_EXT,
			device = 1 << 6,
			lba0 = u8(current_lba),
			lba1 = u8(current_lba >> 8),
			lba2 = u8(current_lba >> 16),
			lba3 = u8(current_lba >> 24),
			lba4 = u8(current_lba >> 32),
			lba5 = u8(current_lba >> 40),
			countl = u8(chunk_sectors),
			counth = u8(chunk_sectors >> 8),
		}
		if is_write do fis.command = SATA_WRITE_DMA_EXT

		port.is = CLEAR_PORT_INTERRUPT_STATUSES
		port.ci = u32(1) << slot

		command_mask := u32(1) << slot
		completed := false
		for spin: u32 = 0; spin < SATA_COMMAND_TIMEOUT; spin += 1 {
			if port.is.task_file_error_status do return .IO_ERROR
			if port.ci & command_mask == 0 {
				completed = true
				break
			}
			pause()
		}
		if !completed do return .TIMEOUT
		if port.is.task_file_error_status do return .IO_ERROR
		if header.prdbc != u32(chunk_bytes) do return .IO_ERROR

		if !is_write {
			copy(data[transferred_bytes:transferred_bytes+chunk_bytes], dma[:chunk_bytes])
		}

		transferred_bytes += chunk_bytes
		current_lba += chunk_sectors
		remaining_sectors -= chunk_sectors
	}

	return .OK
}

sata_read :: proc(source_sector: int, destination_slice: []u8) -> (success: AppLevelSataError) {
	return sata_transfer(source_sector, destination_slice, false)
}

sata_write :: proc(destination_sector: int, source_slice: []u8) -> (success: AppLevelSataError) {
	return sata_transfer(destination_sector, source_slice, true)
}

*/
bit_field_set_then_poll :: proc "contextless" (source: ^$T, $name: string, value: $V, dest: ^$U, $dest_name: string, expected: $E, preserve_mask:Maybe(T) = nil) -> (success: bool) where 
	intrinsics.type_is_bit_field(T) && intrinsics.type_is_bit_field(U) &&
	intrinsics.type_field_bit_offset(T, name) < 32 && intrinsics.type_field_bit_offset(U, dest_name) < 32 &&
	intrinsics.type_field_type(T, name) == V && intrinsics.type_field_type(U, dest_name) == E &&
	size_of(T) == 4 && size_of(U) == 4 &&
	size_of(V) <= 4 && size_of(E) <= 4 {
	preserve := transmute(u32)(preserve_mask.(T) or_else transmute(T)u32(0xffffffff))
	// afaik there's no way to up-transmute with zero extension, so we do this through memory
	input_data: u32
	input_mask :u32: (1<<intrinsics.type_field_bit_size(T, name)) - 1
	(cast(^V)&input_data)^ = value
	input_data &= input_mask
	input_data <<= intrinsics.type_field_bit_offset(T, name)
	source_initial := preserve & transmute(u32)(source^)
	source_initial = source_initial & ~(input_mask << intrinsics.type_field_bit_offset(T, name))
	source_initial = source_initial | input_data
	source^ = transmute(T)source_initial
	intrinsics.atomic_thread_fence(.Release)
	for i in 0..<SATA_COMMAND_TIMEOUT {
		output_mask :u32: (1<<intrinsics.type_field_bit_size(U, dest_name)) - 1
		output_data := transmute(u32)intrinsics.atomic_load(dest)
		output_data = (output_data >> intrinsics.type_field_bit_offset(U, dest_name)) & output_mask
		exp: u32
		(cast(^E)&exp)^ = expected
		if output_data == exp {
			return true
		}
		pause()
	}
	return false
}