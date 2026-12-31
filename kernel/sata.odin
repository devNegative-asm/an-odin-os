package kernel

import "core:fmt"
import "base:runtime"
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

FisType :: enum u8 {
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


PCIHeaderOffset2C :: struct {
	subsystem_vendor_id: u16 `fmt:"04x"`,
	subsystem_id: u16 `fmt:"04x"`,
}

PCIHeaderOffset0 :: struct {
	vendor_id: u16 `fmt:"04x"`,
	device_id: u16 `fmt:"04x"`,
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
SataTaskFile :: bit_field u32 {
	error: bool | 1,
	cs: u8 | 2,
	data_transfer_requested: bool | 1,
	cs1: u8 | 3,
	busy: bool | 1,
	// fuck if I know what any specific error value means.
	task_file_error: u8 | 8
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
	tfd: SataTaskFile,		// 0x20, task file data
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
	command_fis_length_in_dwords: u8 |5,		// Command FIS length in DWORDS, 2 ~ 16
	a: bool | 1,		// ATAPI
	w: bool | 1,		// Write, 1: H2D, 0: D2H
	p: bool | 1,		// Prefetchable
	r: bool | 1,		// Reset
	b: bool | 1,		// BIST
	c: bool | 1,		// Clear busy upon R_OK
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
	dba: rawptr,
	// dbau: u32,
	rsv: u32,
	dbc: bit_field u32 {
		data_byte_count_minus_one: u32 | 22,
		reserved: uint | 9,
		interrupt_on_completion: bool | 1,
	},
}

HBA_CommandTable :: struct #align(256) {
	cfis: struct #raw_union {
		bytes: [64]u8,
		h2d: HostToDeviceCommandFis,
	},
	acmd: [16]u8,
	rsv: [48]u8,
	// this is technically a flexible array of up to 65535 entries
	prdt: [8]HBA_PRDT_Entry,
}

// FIS_Register_H2D :: struct {
// 	fis_type, pmport, command, featurel: u8,
// 	lba0, lba1, lba2, device: u8,
// 	lba3, lba4, lba5, featureh: u8,
// 	countl, counth, icc, control: u8,
// 	rsv: [4]u8,
// }
AtaCommand :: enum u8 {
	NOP = 0,
	CFA_REQUEST_EXTENDED_ERROR_CODE = 3,
	RECALIBRATE0 = 0x10,
	RECALIBRATE1,
	GET_PHYSICAL_ELEMENT_STATUS,
	RECALIBRATE3,
	RECALIBRATE4,
	RECALIBRATE5,
	RECALIBRATE6,
	RECALIBRATE7,
	RECALIBRATE8,
	RECALIBRATE9,
	RECALIBRATEA,
	RECALIBRATEB,
	RECALIBRATEC,
	RECALIBRATED,
	RECALIBRATEE,
	RECALIBRATEF,
	READ_SECTORS,
	READ_SECTORS_WITHOUT_RETRY,
	READ_LONG,
	READ_LONG_WITHOUT_RETRY,
	READ_SECTORS_EXT,
	READ_DMA_EXT,
	READ_DMA_QUEUED_EXT,
	READ_NATIVE_MAX_ADDRESS_EXT,

	READ_MULTIPLE_EXT = 0x29,
	READ_STREAM_DMA_EXT,
	READ_STREAM_EXT,

	READ_LOG_EXT = 0x2f,
	WRITE_SECTORS,
	WRITE_SECTORS_WITHOUT_RETRY,
	WRITE_LONG,
	WRITE_LONG_WITHOUT_RETRY,
	WRITE_SECTORS_EXT,
	WRITE_DMA_EXT,
	WRITE_DMA_QUEUED_EXT,
	SET_MAX_ADDRESS_EXT,
	CFA_WRITE_SECTORS_WITHOUT_ERASE,
	WRITE_MULTIPLE_EXT,
	WRITE_STREAM_DMA_EXT,
	WRITE_STREAM_EXT,
	WRITE_VERIFY,
	WRITE_DMA_FUA_EXT,
	WRITE_DMA_QUEUED_FUA_EXT,
	WRITE_LOG_EXT,
	READ_VERIFY_SECTORS,
	READ_VERIFY_SECTORS_WITHOUT_RETRY,
	READ_VERIFY_SECTORS_EXT,

	ZERO_EXT = 0x44,
	WRITE_UNCORRECTABLE_EXT,
	READ_LOG_DMA_EXT = 0x47,
	ZAC_MANAGEMENT_IN = 0x4A,
	FORMAT_TRACK = 0x50,
	CONFIGURE_STREAM = 0x51,
	WRITE_LOG_DMA_EXT = 0x57,

	TRUSTED_NON_DATA = 0x5B,
	TRUSTED_RECEIVE,
	TRUSTED_RECEIVE_DMA,
	TRUSTED_SEND,
	TRUSTED_SEND_DMA,
	READ_FPDMA_QUEUED,
	WRITE_FPDMA_QUEUED,
	NCQ_NON_DATA = 0x63,
	SEND_FPDMA_QUEUED,
	RECEIVE_FPDMA_QUEUED,

	SEEK0 = 0x70,
	SEEK1,
	SEEK2,
	SEEK3,
	SEEK4,
	SEEK5,
	SEEK6,
	SET_DATE_AND_TIME_EXT = 0x77,
	ACCESSIBLE_MAX_ADDRESS_CONFIGURATION = 0x78,
	SEEK9,
	SEEKA,
	SEEKB,
	REMOVE_ELEMENT_AND_TRUNCATE,
	RESTORE_ELEMENTS_AND_REBUILD,
	REMOVE_ELEMENT_AND_MODIFY_ZONES,
	SEEKF,
	
	CFA_TRANSLATE_SECTOR = 0x87,
	EXECUTE_DEVICE_DIAGNOSTIC = 0x90,
	INITIALIZE_DEVICE_PARAMETERS,
	DOWNLOAD_MICROCODE,
	DOWNLOAD_MICROCODE_DMA,
	STANDBY_IMMEDIATE_FAKE,
	IDLE_IMMEDIATE_FAKE,
	MUTATE_EXT,
	IDLE_FAKE,
	CHECK_POWER_MODE_FAKE,
	SLEEP_FAKE,

	ZAC_MANAGEMENT_OUT = 0x9F,
	PACKET,
	IDENTIFY_PACKET_DEVICE,
	SERVICE,

	SMART = 0xB0,
	DEVICE_CONFIGURATION_OVERLAY,
	SET_SECTOR_CONFIGURATION_EXT,
	SANITIZE_DEVICE = 0xB4,
	NV_CACHE = 0xB6,
	CFA_ERASE_SECTORS = 0xC0,
	READ_MULTIPLE = 0xC4,
	WRITE_MULTIPLE,
	SET_MULTIPLE_MODE,
	READ_DMA_QUEUED,
	READ_DMA,
	READ_DMA_WITHOUT_RETRY,
	WRITE_DMA,
	WRITE_DMA_WITHOUT_RETRY,
	WRITE_DMA_QUEUED,
	CFA_WRITE_MULTIPLE_WITHOUT_ERASE,
	WRITE_MULTIPLE_FUA_EXT,

	CHECK_MEDIA_CARD_TYPE = 0xD1,
	GET_MEDIA_STATUS = 0xDA,
	ACKNOWLEDGE_MEDIA_CHANGE = 0xDB,
	BOOT_POST_BOOT = 0xDC,
	BOOT_PRE_BOOT = 0xDD,
	MEDIA_LOCK,
	MEDIA_UNLOCK,
	STANDBY_IMMEDIATE,
	IDLE_IMMEDIATE,
	STANDBY,
	IDLE,
	READ_BUFFER,
	CHECK_POWER_MODE,
	SLEEP,
	FLUSH_CACHE,
	WRITE_BUFFER,
	READ_BUFFER_DMA,
	FLUSH_CACHE_EXT,
	WRITE_BUFFER_DMA,
	IDENTIFY_DEVICE,
	MEDIA_EJECT,
	IDENTIFY_DEVICE_DMA,
	SET_FEATURES,
	SECURITY_SET_PASSWORD = 0xF1,
	SECURITY_UNLOCK,
	SECURITY_ERASE_PREPARE,
	SECURITY_ERASE_UNIT,
	SECURITY_FREEZE_LOCK,
	SECURITY_DISABLE_PASSWORD,
	READ_NATIVE_MAX_ADDRESS = 0xF8,
	SET_MAX_ADDRESS,
}
#assert(u8(AtaCommand.READ_NATIVE_MAX_ADDRESS_EXT) == 0x27)
#assert(u8(AtaCommand.READ_SECTORS_EXT) == 0x24)
#assert(u8(AtaCommand.READ_DMA_EXT) == 0x25)
#assert(u8(AtaCommand.WRITE_SECTORS_EXT) == 0x34)
#assert(u8(AtaCommand.READ_VERIFY_SECTORS) == 0x40)
#assert(u8(AtaCommand.READ_FPDMA_QUEUED) == 0x60)
#assert(u8(AtaCommand.REMOVE_ELEMENT_AND_TRUNCATE) == 0x7C)
#assert(u8(AtaCommand.SEEKF) == 0x7F)
#assert(u8(AtaCommand.MUTATE_EXT) == 0x96)
#assert(u8(AtaCommand.SLEEP_FAKE) == 0x99)
#assert(u8(AtaCommand.SERVICE) == 0xA2)
#assert(u8(AtaCommand.READ_DMA_WITHOUT_RETRY) == 0xC9)
#assert(u8(AtaCommand.WRITE_DMA_QUEUED) == 0xCC)
#assert(u8(AtaCommand.STANDBY_IMMEDIATE) == 0xE0)
#assert(u8(AtaCommand.SLEEP) == 0xE6)
#assert(u8(AtaCommand.WRITE_BUFFER_DMA) == 0xEB)
#assert(u8(AtaCommand.SECURITY_DISABLE_PASSWORD) == 0xF6)

HostToDeviceCommandFis :: struct {
	fis_type: FisType,
	using flags: bit_field u8 {
		pmport: u8 | 4,
		rsv0: u8 | 3,
		command: bool | 1,
	},
	ata_command: AtaCommand,
	featurel: u8,
	lba0, lba1, lba2: u8,
	device: bit_field u8 {
		lba_highest_4_bits_or_chs_head_lowest_4_bits: u8 | 4,
		// make this 0
		device_select: u8 | 1,
		// make this 0
		reserved0: u8 | 1,
		addressing_mode: enum u8 {CHS, LBA} | 1,
		// make this 0
		reserved1: u8 | 1,
	},
	lba3, lba4, lba5: u8,
	featureh: u8,
	count: u16,
	icc: u8,
	control: u8,
	rsv1: u32,
}

#assert(size_of(HBA_CommandTable) == 256)

Sata_State :: struct {
	dma_lock: SuspendLock,
	port: ^HBA_Port,
	port_reset_required: bool,
	command_list: []HBA_CommandHeader,
	command_tables: []HBA_CommandTable,
	dma_buffer: []u8,
	initialized: bool,
}

SATA_COMMAND_TABLES_OFFSET :: 0x600
SATA_COMMAND_TABLE_STRIDE :: 0x100
SATA_DMA_BUFFER_OFFSET :: 0x2600
SATA_COMMAND_TIMEOUT :: 10000000
SATA_FAST_PATH_WAIT ::    100000
SATA_READ_DMA_EXT :: 0x25
SATA_WRITE_DMA_EXT :: 0x35
SATA_PXIS_TFES :: u32(1) << 30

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

read_pci :: proc "contextless" (addr: PciAddress) -> (value: u32) {
	out_dword(CONFIG_ADDRESS, transmute(u32)addr)
	value = in_dword(CONFIG_DATA)
	return value
}

sata_wait_u32_mask :: proc "contextless" (value: ^u32, mask, expected: u32) -> bool {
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

write_pci :: proc "contextless" (addr: PciAddress, value: u32) {
	out_dword(CONFIG_ADDRESS, transmute(u32)addr)
	out_dword(CONFIG_DATA, value)
}

init_sata :: proc "contextless" () {
	_, sata_device_exists := sata_globals.sata_controller.(PciAddress)
	if sata_device_exists do return
	for bus_number: u16 = 0; bus_number < 256; bus_number += 1 {
		for device_number: u8 = 0; device_number < 32; device_number += 1 {
			function_limit:u8 = 8
			for function: u8 = 0; function < function_limit; function += 1 {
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
				addr.offset = 0xC
				header_offset_c := transmute(PCIHeaderOffsetC)read_pci(addr)
				header_type := header_offset_c.header_type & 0x7f
				addr.offset = 0
				if header_offset_c.header_type & 0x80 != 0x80 {
					// not multi-function
					function_limit = 1
				}
				
				// SATA controller with AHCI 1.0 interface
				if header_offset_8.class_code == 1 && header_offset_8.subclass == 6 && header_offset_8.prog_if == 1 {
					// we have found a usable sata device.
				} else {
					// there's other stuff like vga and ethernet, but we're not doing that yet.
					if header_offset_8.class_code == 0x0C && header_offset_8.subclass == 0x03 {
						// USB devices
						switch header_offset_8.prog_if {
							case 0x00:
								append(&usb_globals.uhci_controllers, UsbController{pci_address = addr})
							case 0x10:
								append(&usb_globals.ohci_controllers, UsbController{pci_address = addr})
							case 0x20:
								append(&usb_globals.ehci_controllers, UsbController{pci_address = addr})
							case 0x30:
								append(&usb_globals.xhci_controllers, UsbController{pci_address = addr})
							case 0xFE:
								append(&usb_globals.usb_devices, UsbController{pci_address = addr})
						}
					}
					kprint_exclusive("found a PCI header class #",header_offset_8.class_code, " subclass #", header_offset_8.subclass, " prog_if=", header_offset_8.prog_if, "\n")
					continue
				}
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
				bar5 &= 0xFFFFFFF0
				// I would map it as uncacheable, but bootstrap part 2 does this for me.
				identity_map_page(u64(bar5 >> 12), .UNCACHEABLE, false, true, false)
				identity_map_page(u64(bar5 >> 12) + 1, .UNCACHEABLE, false, true, false)
				flush_tlb(rawptr(uintptr(u64(bar5 >> 12) << 12)))
				abar := cast(^HBA_Memory)uintptr(bar5)

				if abar.cap2.bios_handoff {
					bohc := abar.bohc
					bohc.os_owned_semaphore = true
					intrinsics.atomic_store(&abar.bohc, bohc)
					change_of_ownership_accepted: {
						//wait for 25ms
						ts0 := rdtsc()
						for f32(rdtsc() - ts0) / f32(interrupt_globals.tsc_frequency) < 0.025 {
							hlt()
						}
						bohc = intrinsics.atomic_load(&abar.bohc)
						// we need to wait up to another 2 seconds
						ts0 = rdtsc()
						for f32(rdtsc() - ts0) / f32(interrupt_globals.tsc_frequency) < 2 && intrinsics.atomic_load(&abar.bohc).bios_busy {
							hlt()
						}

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
					}
					pi &= pi - 1
				}
				if !found_port do continue
				port := &abar.ports[port_number]
				port.ie = HBA_PortInterruptFlags{}

				bit_field_set_then_poll(&port.cmd, "interface_communication_control", SataPortCommandLevel.ACTIVE, &port.cmd, "interface_communication_control", SataPortCommandLevel.IDLE, nil) or_continue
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
				bit_field_set_then_poll(&port.cmd, "start", false, &port.cmd, "command_list_running", false, nil) or_continue
				bit_field_set_then_poll(&port.cmd, "fis_receive_enable", false, &port.cmd, "fis_receive_running", false, nil) or_continue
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
				command_tables := (cast([^]HBA_CommandTable)(base + SATA_COMMAND_TABLES_OFFSET))[:abar.cap.NCS + 1]
				dma_buffer := (cast([^]u8)(base + SATA_DMA_BUFFER_OFFSET))[:0x4000 - SATA_DMA_BUFFER_OFFSET]
				for &command, slot in command_list {
					table_address := base + SATA_COMMAND_TABLES_OFFSET + uintptr(slot) * SATA_COMMAND_TABLE_STRIDE
					command.ctba =table_address
				}

				bit_field_set_then_poll(&port.cmd, "fis_receive_enable", true, &port.cmd, "fis_receive_running", true, nil) or_continue
				bit_field_set_then_poll(&port.cmd, "start", true, &port.cmd, "command_list_running", true, nil) or_continue

				addr.offset = 0
				sata_globals.sata_state = Sata_State{
					port = port,
					command_list = command_list,
					command_tables = command_tables,
					dma_buffer = dma_buffer,
					initialized = true,
				}
				sata_globals.sata_controller = addr
				return
			}
		}
	}
}


AppLevelSataError :: enum {
	OK,
	INVALID_INPUT,
	NO_SATA_DEVICE_INITIALIZED,
	SATA_SETUP_ERROR,
	ALL_SLOTS_TAKEN,
	IO_ERROR,
	TIMEOUT,
	RESTART_REQUIRED,
}

// for kernel loops which would otherwise spin for a long time, this one will suspend if it waits too long
// We don't want to suspend forever because we'll be holding the suspend_lock and it's better to report the error sooner rather than wait for potentially thousands of cycles of the task queue
pause_suspend_if_slow :: proc(i: int) {
	if i % SATA_FAST_PATH_WAIT == SATA_FAST_PATH_WAIT - 1 {
		task_suspend()
	} else {
		pause()
	}
}

// must be called while running a kernel task
sata_transfer :: proc(sector: int, data: []u8, is_write: bool) -> (bytes_copied: int, success: AppLevelSataError) {
	if len(data) & 0x1ff != 0 do return 0, .INVALID_INPUT
	if sector < 0 do return 0, .INVALID_INPUT
	if !sata_globals.sata_state.initialized do return 0, .NO_SATA_DEVICE_INITIALIZED
	if len(data) == 0 do return 0, .OK
	max_sector_count := u64(1) << 48
	first_sector := u64(sector)
	num_sectors := u64(len(data)) >> 9
	last_sector := first_sector + num_sectors
	if last_sector < first_sector do return 0, .INVALID_INPUT
	if last_sector > max_sector_count do return 0, .INVALID_INPUT
	if first_sector > max_sector_count do return 0, .INVALID_INPUT
	state := &sata_globals.sata_state
	port := state.port
	max_dma_bytes_per_command := u64(len(state.dma_buffer)) & transmute(u64)i64(-512)
	max_dma_sectors_per_command := min(max_dma_bytes_per_command >> 9, u64(max(u16)))
	if max_dma_sectors_per_command < 1 do return 0, .SATA_SETUP_ERROR
	num_sectors_in_tranfer :u64= 0

	// since we only support 1 DMA region right now, we will enforce single ownership of it.
	suspend_lock(&sata_globals.sata_state.dma_lock)

	defer if success == .TIMEOUT || success == .RESTART_REQUIRED {
		sata_globals.sata_state.port_reset_required = true
		// best effort attempt to restart the port. If it times out again, I think we give up?
		if bit_field_set_then_poll(&port.cmd, "start", false, &port.cmd, "command_list_running", false, context) {
			if bit_field_set_then_poll(&port.cmd, "fis_receive_enable", false, &port.cmd, "fis_receive_running", false, context) {
				port.is = CLEAR_PORT_INTERRUPT_STATUSES
				port.serr = transmute(SataError)u32(0xFFFFFFFF)
				bit_field_set_then_poll(&port.cmd, "fis_receive_enable", true, &port.cmd, "fis_receive_running", true, context)
				bit_field_set_then_poll(&port.cmd, "start", true, &port.cmd, "command_list_running", true, context)
				sata_globals.sata_state.port_reset_required = false
			}
		}
	}
	for sector_index :u64= 0; sector_index < num_sectors; sector_index += num_sectors_in_tranfer {
		already_copied := int(sector_index * 512)
		num_sectors_in_tranfer = min(max_dma_sectors_per_command, num_sectors - sector_index)
		num_bytes_in_transfer := num_sectors_in_tranfer << 9
		sector := sector_index + first_sector
		if sata_globals.sata_state.port_reset_required || !(port.cmd.start && port.cmd.fis_receive_running) {
			return already_copied, .RESTART_REQUIRED
		}
		if is_write {
			copy(state.dma_buffer[:num_bytes_in_transfer], data[sector_index << 9:])
		}
		taskfile_status := &port.tfd
		wait_for_not_busy: {
			for i in 0..<SATA_COMMAND_TIMEOUT {
				task_file := intrinsics.volatile_load(&port.tfd)
				if !(task_file.data_transfer_requested || task_file.busy) {
					break wait_for_not_busy
				}
				pause_suspend_if_slow(i)
			}
			return already_copied, .TIMEOUT
		}
		slot: u32
		find_slot: {
			for i in 0..<SATA_COMMAND_TIMEOUT {
				SACT_CI_COMBINED :: struct {
					sact: u32,
					ci: u32,
				}
				combined := (cast(^SACT_CI_COMBINED)&port.sact)^
				slots_already_in_use_or_requested := combined.ci | port.sact
				// upcast to u64 so the upper bits are zeroed and we're guaranteed to find a 0 somewhere.
				lowest_unallocated_slot := intrinsics.count_trailing_ones(u64(slots_already_in_use_or_requested))
				if lowest_unallocated_slot >= u64(len(state.command_list)) {
					pause_suspend_if_slow(i)
					continue
				}
				//TODO: mutex around each slot & use different DMA regions to increase paralellism
				slot = u32(lowest_unallocated_slot)
				break find_slot
			}
			return already_copied, .ALL_SLOTS_TAKEN
		}
		command_table := &state.command_tables[slot]
		memfill_u8(command_table, 0, size_of(HBA_CommandTable))
		command_table.prdt[0].dba = raw_data(state.dma_buffer)
		command_table.prdt[0].dbc.data_byte_count_minus_one = u32(num_bytes_in_transfer - 1)
		// CPU interrupts are disabled at the port level, but this allows it to set the interrupt flags.
		command_table.prdt[0].dbc.interrupt_on_completion = true
		header := &state.command_list[slot]
		header^={}
		// this is how many entries of the prdt[N] table we are using. Currently the max is 8, the max possible is 65535. but we are only using 1.
		header.prdtl = 1
		H2D_FIS_LEN :: size_of(HostToDeviceCommandFis) / 4
		#assert(H2D_FIS_LEN == 5)
		header.command_fis_length_in_dwords = H2D_FIS_LEN
		header.ctba = uintptr(command_table)
		header.w = is_write
		lba_bytes := transmute([8]u8)sector // the top 2 bytes go unused. We already checked they are all 0s
		command_table.cfis.h2d = HostToDeviceCommandFis {
			fis_type = .REG_H2D,
			command = true,
			ata_command = is_write ? .WRITE_DMA_EXT : .READ_DMA_EXT,
			lba0 = lba_bytes[0],
			lba1 = lba_bytes[1],
			lba2 = lba_bytes[2],
			lba3 = lba_bytes[3],
			lba4 = lba_bytes[4],
			lba5 = lba_bytes[5],
			count = u16(num_sectors_in_tranfer),
			device = {
				addressing_mode = .LBA,
			}
		}
		port.is = CLEAR_PORT_INTERRUPT_STATUSES
		mask := u32(1) << slot
		port.ci = mask
		command_completion: {
			for i in 0..<SATA_COMMAND_TIMEOUT {
				if port.ci & mask == 0 {
					break command_completion
				}
				pause_suspend_if_slow(i)
			}
			return already_copied, .TIMEOUT
		}
		if port.is.task_file_error_status {
			port.is = CLEAR_PORT_INTERRUPT_STATUSES
			return already_copied, .IO_ERROR
		}
		if !is_write {
			copy(data[sector_index << 9:], state.dma_buffer[:num_bytes_in_transfer])
		}
	}
	return len(data), .OK
}

// must be called while running a kernel task
sata_read :: proc(source_sector: int, destination_slice: []u8) -> (bytes_written: int, success: AppLevelSataError) {
	return sata_transfer(source_sector, destination_slice, false)
}

// must be called while running a kernel task
sata_write :: proc(destination_sector: int, source_slice: []u8) -> (bytes_written: int, success: AppLevelSataError) {
	return sata_transfer(destination_sector, source_slice, true)
}

bit_field_set_then_poll :: proc "contextless" (source: ^$T, $name: string, value: $V, dest: ^$U, $dest_name: string, expected: $E, ctx:Maybe(runtime.Context), preserve_mask:Maybe(T) = nil) -> (success: bool) where 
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
		output_data := transmute(u32)intrinsics.volatile_load(dest)
		output_data = (output_data >> intrinsics.type_field_bit_offset(U, dest_name)) & output_mask
		exp: u32
		(cast(^E)&exp)^ = expected
		if output_data == exp {
			return true
		}
		ok: bool
		if context, ok = ctx.(runtime.Context); ok {
			pause_suspend_if_slow(i)
		} else {
			pause()
		}
	}
	return false
}