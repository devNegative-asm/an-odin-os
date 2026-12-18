package kernel

import "base:intrinsics"
// the sata driver in sataloader.asm is entirely vibe coded and I don't really trust it to do anything more than load the kernel. I'll put my ACTUAL sata implementation here an maybe call it instead of using sataloader at some point in the future

CONFIG_ADDRESS :: 0xCF8
CONFIG_DATA :: 0xCFC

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

SATA_CommandAndStatusBits :: enum {
	START = 0,
	SPIN_UP = 1,
	POWER_ON = 2,
	COMMAND_LIST_OVERRIDE = 3,
	FIS_RECEIVE_ENABLE = 4,
	FIS_RECEIVE_RUNNING = 14,
	COMMAND_LIST_RUNNING = 15,
	COLD_PRESENCE_STATE = 16,
}
SATA_CommandAndStatus :: bit_set [SATA_CommandAndStatusBits; u32]

HBA_Port :: struct {
	clb: rawptr,		// 0x00, command list base address, 1K-byte aligned
	/*clbu: u32,*/		// 0x04, command list base address upper 32 bits
	fb: rawptr,		// 0x08, FIS base address, 256-byte aligned
	/*fbu: u32,*/		// 0x0C, FIS base address upper 32 bits
	is: u32,		// 0x10, interrupt status
	ie: u32,		// 0x14, interrupt enable
	cmd: SATA_CommandAndStatus,		// 0x18, command and status
	rsv0: u32,		// 0x1C, Reserved
	tfd: u32,		// 0x20, task file data
	sig: SataSignature,		// 0x24, signature
	ssts: u32,		// 0x28, SATA status (SCR0:SStatus)
	sctl: u32,		// 0x2C, SATA control (SCR2:SControl)
	serr: u32,		// 0x30, SATA error (SCR1:SError)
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

HBA_Memory :: struct {
	// 0x00 - 0x2B, Generic Host Control
	cap: HBA_Cap,		// 0x00, Host capability
	ghc: u32,		// 0x04, Global host control
	is: u32,		// 0x08, Interrupt status
	pi: u32,		// 0x0C, Port implemented
	vs: u32,		// 0x10, Version
	ccc_ctl: u32,	// 0x14, Command completion coalescing control
	ccc_pts: u32,	// 0x18, Command completion coalescing ports
	em_loc: u32,		// 0x1C, Enclosure management location
	em_ctl: u32,		// 0x20, Enclosure management control
	cap2: u32,		// 0x24, Host capabilities extended
	bohc: u32,		// 0x28, BIOS/OS handoff control and status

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
	ctba: u32 | 32,		// Command table descriptor base address
	ctbau: u32 | 32,		// Command table descriptor base address upper 32 bits

	// DW4 - 7
	rsv1: u32 | 32,	// Reserved
	rsv2: u32 | 32,	// Reserved
	rsv3: u32 | 32,	// Reserved
	rsv4: u32 | 32,	// Reserved
}

read_pci :: proc(addr: PciAddress) -> (value: u32) {
	out_dword(CONFIG_ADDRESS, transmute(u32)addr)
	value = in_dword(CONFIG_DATA)
	return value
}

sata_globals : struct {
	sata_controller: Maybe(PciAddress)
}

SataError :: enum {
	OK,
	INVALID_INPUT,
	NO_SATA_DEVICE_INITIALIZED,
}

sata_run :: proc (source_sector: int, destination_slice: []u8) -> (success: SataError) {
	if len(destination_slice) % 512 != 0 do return .INVALID_INPUT
	if uintptr(raw_data(destination_slice)) % 512 != 0 do return .INVALID_INPUT
	if source_sector < 0 do return .INVALID_INPUT
	controller, ok := sata_globals.sata_controller.(PciAddress)
	if !ok {
		return .NO_SATA_DEVICE_INITIALIZED
	}
	// destination_slice is using virtual addresses, so we need to read from the sata device into volatile_superpage then copy it from there

}


sata_init :: proc () {
	sata_addr, sata_device_exists := sata_globals.sata_controller.(PciAddress)
	if !sata_device_exists do for device_number :u8= 0; device_number < 32; device_number+=1 {
		for bus_number :u16= 0; bus_number < 256; bus_number += 1 {
			for function :u8= 0; function < 8; function += 1 {
				addr := PciAddress{
					bus_number = bus_number,
					device_number = device_number,
					function = function,
					enable = true,
					offset = 8
				}
				data := read_pci(addr)
				error := data == max(u32)
				if error do continue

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

				addr.offset = 0x24
				bar5 := read_pci(addr)
				if bar5 == 0xffffffff do continue
				kprintfln_exclusive("abar = %p", rawptr(uintptr(bar5)))
				identity_map_page(u64(bar5 >> 12), .UNCACHEABLE, false, true, false)
				flush_tlb(rawptr(uintptr(u64(bar5 >> 12) << 12)))
				abar := cast(^HBA_Memory)uintptr(bar5)
				pi := abar.pi
				port_number: u32
				found_port: bool
				for pi != 0 {
					pn := intrinsics.count_trailing_zeros(pi)
					port := &abar.ports[pn]
					port_attached := port.ssts & 0xf == 0x03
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
				// block until FR and CR are clear
				port := &abar.ports[port_number]
				for (port.cmd & {.COMMAND_LIST_RUNNING, .FIS_RECEIVE_RUNNING} != {}) {
					pause()
				}
				// volatile_superpage is mapped uncacheable, and has up to 2MB of storage.
				// the first 4k in volatile_superpage will be used for the command and fis buffers.
				port.clb = rawptr(uintptr(&volatile_superpage.pages[0]))
				port.fb = rawptr(uintptr(&volatile_superpage.pages[0]) + 2048)

				command_list := (cast([^]HBA_CommandHeader)port.clb)[:abar.cap.NCS + 1]
				kprintfln_exclusive("cap = %d", len(command_list))




				sata_globals.sata_controller = addr
			}
		}
	}
}