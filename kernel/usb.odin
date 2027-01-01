package kernel

import "core:slice"
import "base:intrinsics"
import "../page_allocator"

UsbSlotContext :: struct {
	using zero: bit_field u32 {
		route_string: u32 | 20,
		speed: u8 | 4,
		reserved_1: u8 | 1,
		multi_tt: bool | 1,
		hub: bool | 1,
		context_entries: u8 | 5,
	},
	using one: bit_field u32 {
		// microseconds
		max_exit_latency: u16 | 16,
		root_hub_port_number: u8 | 8,
		number_of_ports: u8 | 8,
	},
	using two: bit_field u32 {
		parent_hub_slot_id: u8 | 8,
		parent_port_number: u8 | 8,
		tt_think_time: u8 | 2,
		reserved_2: u8 | 4,
		interrupter_target: u16 | 10,
	},
	using three: bit_field u32 {
		usb_device_address: u8 | 8,
		reserved_3: u32 | 19,
		slot_state: enum u8 {DISABLED_ENABLED, DEFAULT, ADDRESSED, CONFIGURED} | 5,
	},
	other_reserved: [4]u32,
}
UsbEndpointContext :: struct {
	using zero: bit_field u32 {
		ep_state: enum u8 {DISABLED, RUNNING, HALTED, STOPPED, ERROR} | 3,
		reserved_1: u8 | 5,
		mult: u8 |2,
		max_primary_streams: u8 | 5,
		linear_stream_array: bool | 1,
		interval: u8 | 8,
		max_endpoint_service_time_interval_payload_high: u8 | 8,
	},
	using one: bit_field u32 {
		reserved_2: bool | 1,
		error_count: u8 | 2,
		endpoint_type: enum u8 { NOT_VALID, ISOCH_OUT, BULK_OUT, INTERRUPT_OUT, CONTROL, ISOCH_IN, BULK_IN, INTERRUPT_IN, } | 3,
		reserved_3: bool | 1,
		host_initiate_disable: bool | 1,
		max_burst_size: u8 | 8,
		max_packet_size: u16 | 16,
	},
	using two: struct #raw_union {
		tr_dequeue_pointer: rawptr,
		using flags: bit_field u64 {
			dequeue_cycle_state: bool | 1,
			reserved_4: u8 | 3,
		}
	},
	using three: struct {
		average_trb_length: u16,
		max_endpoint_service_time_interval_payload_low: u16,
	},
	other_reserved: [3]u32,
}
#assert(size_of(UsbSlotContext) == size_of(UsbEndpointContext) && size_of(UsbSlotContext) == 32)
UsbInterruptRegisterSet_IMAN :: bit_field u32 {
	interrupt_pending: bool | 1,
	interrupt_enable: bool | 1,
}
UsbInterruptRegisterSet_IMOD :: bit_field u32 {
	interrupter_moderation_interval: u16 | 16,
	interrupter_moderation_counter: u16 | 16,
}
UsbInterruptRegisterSet_ERSTS :: bit_field u32 {
	event_ring_segment_table_size: u16 | 16,
}
UsbInterruptRegisterSet_ERSTBA :: struct #raw_union {
	event_ring_segment_table_base_address_u32s: struct {
		low, high: u32
	},
	// requires 64 bit alignment
	event_ring_segment_table_base_address: rawptr
}
UsbInterruptRegisterSet_ERDP :: struct #raw_union {
	event_ring_dequeue_pointer_u32s: struct {
		low, high: u32
	},
	event_ring_dequeue_pointer: rawptr,
	using flags: bit_field u32 {
		dequeue_erst_segment_index: u8 | 3,
		event_handler_busy: bool | 1,
	}
}
UsbInterruptRegisterSet :: struct {
	using iman: UsbInterruptRegisterSet_IMAN,
	using imod: UsbInterruptRegisterSet_IMOD,
	using ersts: UsbInterruptRegisterSet_ERSTS,
	reserved_0c: u32,
	using erstba: UsbInterruptRegisterSet_ERSTBA,
	using erdp: UsbInterruptRegisterSet_ERDP,
}
#assert(size_of(UsbInterruptRegisterSet) == 0x20)
XHCI_RuntimeRegisters :: struct {
	using mfindex_word: bit_field u32 {
		mfindex: u16 | 14
	},
	reserved: [7]u32,
	interrupter_register_sets: [1024]UsbInterruptRegisterSet
}
#assert(size_of(XHCI_RuntimeRegisters) == 0x8020)
UsbDeviceContext :: struct #align(64) {
	slot_context: UsbSlotContext,
	endpoint_contexts: [31]UsbEndpointContext
}
#assert(size_of(UsbDeviceContext) == 1024)

UsbPortStateMachine :: enum {
	UNKNOWN,
	DISCONNECTED,
	CONNECTED,
	CONNECTED_PENDING_RESET,
	WAITING_FOR_ENABLE_SLOT,
	BAD,
}

UsbPortInfo :: struct {
	supported_protocol: XHCI_ExtendedCapabilitySupportedProtocol,
	speeds: []XHCI_ExtendedCapabilitySupportedProtocol_SpeedId,
	state_machine: UsbPortStateMachine,
	timeout_counter: int,
	reported_speed_tx: int,
	reported_speed_rx: int,
	listening_addr: uintptr,
}

UsbController :: struct {
	pci_address: PciAddress,
	command_ring_mem: VirtualPhysicalPagesPair,
	dcbaap: VirtualPhysicalPagesPair,
	device_context_objects: VirtualPhysicalPagesPair,
	event_ring_mem: VirtualPhysicalPagesPair,
	port_info: []UsbPortInfo,
	port_control: []UsbPortControl,
	interrupters: []UsbInterruptRegisterSet,
	command_ring: []UsbTRB,
	event_ring: []UsbTRB,
	event_ring_index: int,
	command_ring_enqueue_index: int,
	command_ring_dequeue_index: int,
	doorbell_registers: ^XHCI_DoorbellArray,
	command_ring_cycle_state: bool,
	event_ring_cycle_state: bool,
}
UsbEventRingSegmentTableEntry :: struct {
	// low 6 bits are reserved, so 64 byte aligned
	ring_segment_base_address: rawptr,
	using ring_segment_size: bit_field u64 {
		// must be in the range [16, 4096]. Can be any of those, but the backing memory must occupy a multiple of 64 bytes, or 4 TRBs.
		rss: u16 | 16,
	}
}
XHCI_Configuration :: struct {
	caplength: u8,
	rsvd: u8,
	hci_version: u16,
	hcs_params_1: bit_field u32 {
		max_slots: u8 | 8,
		max_interrupters: u16 | 11,
		reserved: u8 | 5,
		max_ports: u8 | 8,
	},
	hcs_params_2: bit_field u32 {
		isochronous_scheduling_threshold: u8 | 4,
		event_ring_segment_table_max: u8 | 4,
		reserved: u16 | 13,
		max_scratchpad_buffers_high: u16 | 5,
		scratchpad_restore: bool | 1,
		max_scratchpad_buffers_low: u16 | 5,
	},
	hcs_params_3: u32,
	hccparams1: bit_field u32 {
		addressing_64_bit: bool | 1,
		bandwidth_negotiation_capability: bool | 1,
		context_size: u8 | 1, // context size = 32 * (context_size + 1)
		port_power_control: bool | 1,
		port_indicators: bool | 1,
		light_hc_reset_capability: bool | 1,
		latency_tolerance_messaging_capability: bool | 1,
		no_secondary_sid_support: bool | 1,
		parse_all_event_data: bool | 1,
		stopped_short_packet_capability: bool | 1,
		stopped_edtla_capability: bool | 1,
		contiguous_frameid_capability: bool | 1,
		// 2^(paxPSASize + 1)
		maximum_primary_stream_array_size: u8 | 4,
		// relative offset from the base to the beginning of the first extended capability in dwords (base + 4 * pointer)
		xhci_extended_capabilities_pointer: u64 | 16,
	},
	doorbell_offset,
	runtime_registers_space_offset,
	capability_parameters_2: u32,
}
XHCI_OperationalCommandRegister :: bit_field u32 {
	run_stop: bool | 1,
	host_controller_reset: bool | 1,
	interrupt_enable: bool | 1,
	host_system_error_enable: bool | 1,
	reserved: u8 | 3,
	light_host_controller_reset: bool | 1,
	controller_save_state: bool | 1,
	controller_restore_state: bool | 1,
	enable_wrap_event: bool | 1,
	enable_u3_mfindex_stop: bool | 1,
	reserved1: bool | 1,
	cem_enable: bool | 1,
	reserved2: u32 | 18,
}
XHCI_OperationalStatusRegister :: bit_field u32 {
	halted: bool | 1,
	reserved: bool | 1,
	host_system_error: bool | 1,
	event_interrupt: bool | 1,
	port_change_detect: bool | 1,
	reserved1: u8 | 3,
	save_state_status: bool | 1,
	restore_state_status: bool | 1,
	save_restore_error: bool | 1,
	controller_not_ready: bool | 1,
	hce: bool | 1,
}
XHCI_OperationalConfigurationRegister :: bit_field u32 {
	max_slots_enabled: u8 | 8,
	u3_entry_enable: bool | 1,
	configuration_information_enable: bool | 1,
}
XHCI_CommandRingControlRegister :: struct #raw_union #align(4) {
	u32s: struct {
		low: u32,
		high: u32,
	},
	address: rawptr,
	using bits: bit_field u64 {
		ring_cycle_state: bool | 1,
		command_stop: bool | 1,
		command_abort: bool | 1,
		command_ring_running: bool | 1,
		_: u8 | 2,
		address_high: uintptr | 58,
	}
}
XHCI_OperationalDeviceContextBaseAddressArrayPointerRegister :: struct #raw_union #align(4) {
	address: rawptr,
	u32s: struct {
		low: u32,
		high: u32
	}
}
XHCI_Operational :: struct #align(16) {
	usb_command: XHCI_OperationalCommandRegister,
	usb_status: XHCI_OperationalStatusRegister,
	page_size: u16,
	page_size_reserved: u16,
	_idk: [2]u32, // can't be a u64 because u64 aligns higher than [2]u32
	dn_control: u32,
	command_ring_control: XHCI_CommandRingControlRegister,
	_idk2: [4]u32,
	dcbaap: XHCI_OperationalDeviceContextBaseAddressArrayPointerRegister,
	config: XHCI_OperationalConfigurationRegister,
}
UsbDoorbellRegister :: bit_field u32 {
	target: u8 | 8,
	reserved: u8 | 8,
	task_id: u16 | 16
}
XHCI_DoorbellArray :: struct #align(4) {
	doorbell: [1024]UsbDoorbellRegister
}
XHCI_ExtendedCapabilityId :: enum u8 {
	USB_LEGACY_SUPPORT = 1,
	SUPPORTED_PROTOCOL,
	EXTENDED_POWER_MANAGEMENT,
	IO_VIRTUALIZATION,
	MESSAGE_INTERRUPT,
	LOCAL_MEMORY,
	USB_DEBUG_CAPABILITY = 10,
	EXTENDED_MESSAGE_INTERRUPT = 17,
	USB3_TUNNELING_SUPPORT,
}
XHCI_ExtendedCapabilityPointer :: bit_field u32 {
	capability_id: XHCI_ExtendedCapabilityId | 8,
	next_pointer: u8 | 8,
	cap_specific_bits: u16 | 16,
}
XHCI_ExtendedCapabilitySupportedProtocol :: bit_field [4]u32 {
	capability_id: XHCI_ExtendedCapabilityId | 8,
	next_pointer: u8 | 8,
	minor_revision_bcd: u8 | 8,
	major_revision_bcd: u8 | 8,
	name_string: u32 | 32,
	compatible_port_offset: u8 | 8,
	compatible_port_count: u8 | 8,
	// 7.2.2.1.3
	protocol_defined: u16 | 12,
	protocol_speed_id_count: u8 | 4,
}
XHCI_ExtendedCapabilityLegacySupport :: bit_field [2]u32 {
	capability_id: XHCI_ExtendedCapabilityId | 8,
	next_pointer: u8 | 8,
	bios_owned_semaphore: bool | 1,
	_: u8 | 7,
	os_owned_semaphore: bool | 1,
	_: u8 | 7,
	// this thing has a bunch of SMI flags that I don't really care about.
	usblegctlsts: u32 | 32,
}
XHCI_ExtendedCapabilitySupportedProtocol_SpeedId :: bit_field u32 {
	// If a device is attached that operates at the bit rate defined by this PSI Dword, then the value of this field shall be reported in the Port Speed field of PORTSC register (section 5.4.8) of a compatible port.
	// basically that means if you treat this number as an index into an enumerated array, the PORTC has the enum value and this is the array.
	protocol_speed_id_value: u8 | 4,
	protocol_speed_id_exponent: enum u8 {bPS, KbPS, MbPS, GbPS} | 2,
	psi_type: enum u8 {SYMMETRIC, RESERVED, ASYMMETRIC_RX, ASYMMETRIC_TX} | 2,
	duplex: enum u8 {HALF, FULL} | 1,
	_: u8 | 5,
	link_protocol: enum u8 {SUPER_SPEED, SUPER_SPEED_PLUS, GEN_T, RESERVED} | 2,
	speed_id_mantissa: u16 | 16
}
XHCI_ExtendedCapability :: struct #raw_union {
	header: XHCI_ExtendedCapabilityPointer,
	supported_protocol: XHCI_ExtendedCapabilitySupportedProtocol
}
UsbPortLinkState :: enum u8 {U0, U1, U2, U3, DISABLED, RXDETECT, INACTIVE, POLLING, RECOVERY, HOT_RESET, COMPLIANCE_MODE, TEST_MODE, RESUME_STATE = 15}
UsbPortStatusAndControl :: bit_field u32 {
	current_connect_status: bool | 1,
	// write 1 to disable
	port_read_enabled_write_disable: bool | 1,
	tunneled_mode: bool | 1,
	over_current_active: bool | 1,
	port_reset: bool | 1,
	port_link_state: UsbPortLinkState | 4,
	// aka PP
	port_power: bool | 1,
	port_speed: u8 | 4,
	port_indicator_control: enum u8 {OFF, AMBER, GREEN, UNDEFINED} | 2,
	// writes don't update port_link_state unless this is true.
	port_link_state_write_strobe: bool | 1,
	// set when `current_connect_status` or `cold_attach_status` changes. write 1 to clear
	connect_status_change: bool | 1,
	// write 1 to clear. most of these are write 1 to clear.
	port_enabled_disabled_change: bool | 1,
	// write 1 to clear. Reserved on USB2 ports
	warm_port_reset_change: bool | 1,
	over_current_change: bool | 1,
	port_reset_change: bool | 1,
	port_link_state_change: bool | 1,
	port_config_error_change: bool | 1,
	cold_attach_status: bool | 1,
	// write 1 to enable
	wake_on_connect_enable: bool | 1,
	wake_on_disconnect_enable: bool | 1,
	wake_on_over_current_enable: bool | 1,
	_: u8 | 2,
	device_removable: bool | 1,
	warm_port_reset: bool | 1,
}
// same as portsc, but some fields are reserved and read 0.
UsbPortStatusAndControlGenT :: bit_field u32 {
	current_connect_status: bool | 1,
	port_read_enabled_write_disable: bool | 1,
	tunneled_mode: bool | 1,
	_: bool | 1,
	port_reset: bool | 1,
	port_link_state: UsbPortLinkState | 4,
	port_power: bool | 1,
	port_speed: u8 | 4,
	_: u8 | 2,
	port_link_state_write_strobe: bool | 1,
	connect_status_change: bool | 1,
	_: u8 | 3,
	port_reset_change: bool | 1,
	port_link_state_change: bool | 1,
	_: u8 | 7,
	device_removable: bool | 1,
}
UsbPortControl :: struct {
	portsc: struct #raw_union {
		portsc: UsbPortStatusAndControl,
		portsc_gent: UsbPortStatusAndControlGenT
	},
	others: [3]u32
}

// transfer request block

UsbTRB :: struct #align(16) #raw_union {
	no_op: TRB_NO_OP,
	enable_slot: TRB_ENABLE_SLOT,
	port_status_change: TRB_PORT_STATUS_CHANGE,
	link: TRB_LINK,
	command_completion: TRB_COMMAND_COMPLETION
}

TRB_ENABLE_SLOT :: struct {
	low: bit_field u64 { },
	using high: bit_field u64 {
		_: u32 | 32,
		cycle: bool | 1,
		_: u32 | 9,
		type: UsbTRBType | 6,
		slot_type: u8 | 5,
	}
}

TRB_NO_OP :: struct {
	low: bit_field u64 { },
	using high: bit_field u64 {
		_: u32 | 22,
		interrupter_target: u16 | 10,
		cycle: bool | 1,
		ent: bool | 1,
		_: u8 | 2,
		chain: bool | 1,
		interrupt_on_completion: bool | 1,
		_: u8 | 4,
		type: UsbTRBType | 6,
	}
}
TRB_LINK :: struct {
	ring_segment_pointer: rawptr,
	using high: bit_field u64 {
		_: u32 | 22,
		interrupter_target: u16 | 10,
		cycle: bool | 1,
		toggle_cycle: bool | 1,
		_: u8 | 2,
		chain: bool | 1,
		interrupt_on_completion: bool | 1,
		_: u8 | 4,
		type: UsbTRBType | 6,
	}

}
TRB_COMMAND_COMPLETION :: struct {
	command_trb_pointer: uintptr `fmt:"x"`,
	using _: bit_field u64 {
		command_completion_parameter: u32 | 24,
		completion_code: UsbTrbCompletionCode | 8,
		cycle: bool | 1,
		_: u32 | 9,
		type: UsbTRBType | 6,
		virtual_function_id: u8 | 8,
		slot_id: u8 | 8,
	}
}
TRB_PORT_STATUS_CHANGE :: struct {
	using low: bit_field u64 {
		_: u32 | 24,
		port_id: u8 | 8,
	},
	using high: bit_field u64 {
		_: u32 | 24,
		completion_code: UsbTrbCompletionCode | 8,
		cycle: bool | 1,
		_: u16 | 9,
		type: UsbTRBType | 6,
	}
}
UsbTrbCompletionCode :: enum u8 {
	INVALID,
	SUCCESS,
	DATA_BUFFER_ERROR,
	BABBLE_DETECTED,
	TRANSACTION_ERROR,
	TRB_ERROR,
	STALL_ERROR,
	RESOURCE_ERROR,
	BANDWIDTH_ERROR,
	NO_SLOTS_AVAILABLE,
	INVALID_STREAM_TYPE,
	SLOT_NOT_ENABLED,
	ENDPOINT_NOT_ENABLED,
	SHORT_PACKET,
	RING_UNDERRUN,
	RING_OVERRUN,
	VF_EVENT_RING_FULL,
	PARAMETER_ERROR,
	BANDWIDTH_OVERRUN,
	CONTEXT_STATE_ERROR,
	NO_PING_RESPONSE,
	EVENT_RING_FULL,
	INCOMPATIBLE_DEVICE,
	MISSED_SERVICE,
	COMMAND_RING_STOPPED,
	COMMAND_ABORTED,
	STOPPED,
	STOPPED_LENGTH_INVLD,
	STOPPED_PACKET_SHORT,
	MAX_EXIT_LTNCY_2LARG,
	ISOCH_BUFFER_OVERRUN = 31,
	EVENT_LOST_ERROR,
	UNDEFINED_ERROR,
	INVALID_STREAM_ID,
	SECONDARY_BANDWIDTH,
	SPLIT_TRANSACTION,
}
#assert(u32(UsbTrbCompletionCode.MAX_EXIT_LTNCY_2LARG) == 29)
#assert(u32(UsbTrbCompletionCode.SPLIT_TRANSACTION) == 36)
UsbTRBType :: enum u8 {
	// transfer ring only, except for link which can also go in the command ring.
	NORMAL = 1,
	SETUP_STAGE,
	DATA_STAGE,
	STATUS_STAGE,
	ISOCH,
	LINK,
	EVENT_DATA,
	NO_OP,
	// command ring only
	ENABLE_SLOT_COMMAND,
	DISABLE_SLOT_COMMAND,
	ADDRESS_DEVICE_COMMAND,
	CONFIGURE_ENDPOINT_COMMAND,
	EVALUATE_CONTEXT_COMMAND,
	RESET_ENDPOINT_COMMAND,
	STOP_ENDPOINT_COMMAND,
	SET_TR_DEQUEUE_POINTER_COMMAND,
	RESET_DEVICE_COMMAND,
	FORCE_EVENT_COMMAND,
	NEGOTIATE_BANDWIDTH_COMMAND,
	SET_LATENCY_TOLERANCE_VALUE_COMMAND,
	GET_PORT_BANDWIDTH_COMMAND,
	FORCE_HEADER_COMMAND,
	NO_OP_COMMAND,
	GET_EXTENDED_PROPERTY_COMMAND,
	SET_EXTENDED_PROPERTY_COMMAND,
	// event ring only
	TRANSFER_EVENT = 32,
	COMMAND_COMPLETION_EVENT,
	PORT_STATUS_CHANGE_EVENT,
	BANDWIDTH_REQUEST_EVENT,
	DOORBELL_EVENT,
	HOST_CONTROLLER_EVENT,
	DEVICE_NOTIFICATION_EVENT,
	MFINDEX_WRAP_EVENT,
}
#assert(u32(UsbTRBType.FORCE_EVENT_COMMAND) == 18)
#assert(u32(UsbTRBType.NO_OP_COMMAND) == 23)
#assert(u32(UsbTRBType.HOST_CONTROLLER_EVENT) == 37)


usb_globals: struct {
	uhci_controllers: [dynamic; 16]UsbController,
	ohci_controllers: [dynamic; 16]UsbController,
	ehci_controllers: [dynamic; 16]UsbController,
	xhci_controllers: [dynamic; 16]UsbController,
	usb_devices: [dynamic; 16]UsbController,

}
PCI_VENDOR_INTEL :: 0x8086
// https://github.com/torvalds/linux/blob/f69035c81d74357401522b7e4275fa6d7f482a85/drivers/usb/host/pci-quirks.c#L1047
// ^ my computer does that, so it gets implemented :)
// hey, if it works on my machine...
intel_ehci_xhci_handover :: proc() {
	executed_handoff := false
	for &xhci_device in usb_globals.xhci_controllers {
		addr := xhci_device.pci_address
		addr.offset = 0x00
		vendor_and_device := transmute(PCIHeaderOffset0)read_pci(addr)
		if vendor_and_device.vendor_id != PCI_VENDOR_INTEL do continue
		addr.offset = 0x2C
		subsystem := transmute(PCIHeaderOffset2C)read_pci(addr)
		if subsystem.subsystem_vendor_id == 0x104d && subsystem.subsystem_id == 0x90a8 {
			continue
		}
		ehci_partner_exists := false
		for ehci_controller in usb_globals.ehci_controllers {
			companion_addr := ehci_controller.pci_address
			companion_addr.offset = 0x00
			companion_vendor_and_device := transmute(PCIHeaderOffset0)read_pci(companion_addr)
			if companion_vendor_and_device.vendor_id == PCI_VENDOR_INTEL {
				ehci_partner_exists = true
				break
			}
		}
		if !ehci_partner_exists do continue
		PORT_ROUTING_REGISTER :: 0xD0
		PORT_ROUTING_2_0_MASK :: 0xD4
		PORT_SUPERSPEED_ENABLE :: 0xD8
		PORT_ROUTING_3_0_MASK :: 0xDC
		addr.offset = PORT_ROUTING_3_0_MASK
		superspeed_mask := read_pci(addr)
		addr.offset = PORT_SUPERSPEED_ENABLE
		write_pci(addr, superspeed_mask)
		superspeed_actual :u32= read_pci(addr)
		addr.offset = PORT_ROUTING_2_0_MASK
		routing_mask := read_pci(addr)
		addr.offset = PORT_ROUTING_REGISTER
		write_pci(addr, routing_mask)
		swapped_actual :u32= read_pci(addr)
		screenlogf("attempted %04x ports to xHC and enabled SS on %04x\n", routing_mask, superspeed_mask)
		screenlogf("swapped %04x ports to xHC and enabled SS on %04x\n", swapped_actual, superspeed_actual)
		executed_handoff = true
	}
	if executed_handoff {
		time_now := rdtsc()
		// wait ~125ms for any ports disconnected by this handoff to reconnect.
		// if we don't wait, portsc.current_connect_status reads false.
		for rdtsc() < time_now + u64(interrupt_globals.tsc_frequency) / 8 {
			hlt()
		}
	}
}

init_usb :: proc() {
	paging_success, page_existed: bool
	page: ^PageEntryLevel1
	screenlogf("%d USB2 controllers found\n", len(usb_globals.ehci_controllers))
	screenlogf("%d USB3 controllers found\n", len(usb_globals.xhci_controllers))
	for &xhci_device in usb_globals.xhci_controllers {
		addr := xhci_device.pci_address
		addr.offset = 0x04
		command_and_status := transmute(PCIHeaderOffset4)read_pci(addr)
		command_and_status.status = {}
		command_and_status.command.memory_space = true
		command_and_status.command.bus_master = true
		write_pci(addr, transmute(u32)command_and_status)
		addr.offset = 0x10 // BAR0
		bar0 := read_pci(addr)
		addr.offset = 0x14 // BAR1
		bar1 := read_pci(addr)
		base_addr :=(uintptr(bar0) + (uintptr(bar1) << 32)) & ~uintptr(0x0f)
		ensure_mmio_addr_range_is_noncacheable(base_addr, size_of(XHCI_Configuration))
		
		// since this is MMIO range, it's a bit picky about how we access it.
		config_base := cast(^XHCI_Configuration)base_addr
		xhci_config := load_by_volatile_cints(config_base)
		screenlogf("hci version %x\n", xhci_config.hci_version)
		assert(xhci_config.hccparams1.addressing_64_bit)
		runtime_base_addr := base_addr + uintptr(xhci_config.runtime_registers_space_offset)
		ensure_mmio_addr_range_is_noncacheable(runtime_base_addr, size_of(XHCI_RuntimeRegisters))
		runtime_registers := cast(^XHCI_RuntimeRegisters)runtime_base_addr
		doorbell_base_addr := base_addr + uintptr(xhci_config.doorbell_offset)
		ensure_mmio_addr_range_is_noncacheable(doorbell_base_addr, size_of(XHCI_DoorbellArray))
		doorbell_registers := cast(^XHCI_DoorbellArray)doorbell_base_addr
		xhci_device.doorbell_registers = doorbell_registers
		operational_addr := (base_addr + uintptr(xhci_config.caplength))
		operational_registers := cast(^XHCI_Operational)operational_addr
		ensure_mmio_addr_range_is_noncacheable(operational_addr, size_of(XHCI_Operational))

		// BIOS handoff, if applicable
		extended_cap_addr := base_addr
		extended_caps_next_offset := uintptr(xhci_config.hccparams1.xhci_extended_capabilities_pointer) * 4
		for extended_caps_next_offset != 0 {
			extended_cap_addr = extended_cap_addr + extended_caps_next_offset
			ensure_mmio_addr_range_is_noncacheable(extended_cap_addr, 4)
			extended_cap_header :XHCI_ExtendedCapabilityPointer= intrinsics.volatile_load(cast(^XHCI_ExtendedCapabilityPointer)extended_cap_addr)
			if extended_cap_header.capability_id == .USB_LEGACY_SUPPORT {
				ensure_mmio_addr_range_is_noncacheable(extended_cap_addr, size_of(XHCI_ExtendedCapabilityLegacySupport))
				capsptr := cast(^XHCI_ExtendedCapabilityLegacySupport)extended_cap_addr
				caps := load_by_volatile_cints(capsptr)
				screenlogf("legacy support detected. BIOS owned? %v\n", caps.bios_owned_semaphore)
				// USBLEGSUP specifically allows byte-granularity writes
				direct_store_low_u8(rawptr(extended_cap_addr + 3), 1)
				time_now := rdtsc()
				for rdtsc() < time_now + u64(interrupt_globals.tsc_frequency) {
					caps = load_by_volatile_cints(capsptr)
					if caps.os_owned_semaphore && !caps.bios_owned_semaphore {
						break
					}
					pause()
				}
			}
			extended_caps_next_offset = uintptr(extended_cap_header.next_pointer) * 4
		}

		registers := load_by_volatile_cints(operational_registers)
		
		wait_for_ready(&operational_registers.usb_status)
		intrinsics.volatile_store(&operational_registers.usb_command, XHCI_OperationalCommandRegister{
			run_stop = false,
			interrupt_enable = false,
		})
		for !intrinsics.volatile_load(&operational_registers.usb_status).halted {
			pause()
		}
		wait_for_ready(&operational_registers.usb_status)
		intrinsics.volatile_store(&operational_registers.usb_command, XHCI_OperationalCommandRegister{
			host_controller_reset = true,
		})
		for intrinsics.volatile_load(&operational_registers.usb_command).host_controller_reset {
			pause()
		}
		wait_for_ready(&operational_registers.usb_status)
		max_slots := xhci_config.hcs_params_1.max_slots
		intrinsics.volatile_store(&operational_registers.config, XHCI_OperationalConfigurationRegister{
			max_slots_enabled = xhci_config.hcs_params_1.max_slots
		})
		
		command_page_pair: VirtualPhysicalPagesPair = allocate_virtual_physical_pair(0) or_else panic("error allocating command page for USB")
		page, paging_success, page_existed = insert_new_page(command_page_pair.virtual.uintptr, command_page_pair.physical.uintptr, .UNCACHEABLE, false, false)
		assert(paging_success && !page_existed)
		command_page :^[0x1000]u8 = auto_cast command_page_pair.virtual.rawptr
		command_trbs := slice.reinterpret([]UsbTRB, command_page[:])
		intrinsics.mem_zero(command_page, 0x1000)
		command_control: XHCI_CommandRingControlRegister
		command_control.address = command_page_pair.physical.rawptr
		command_control.bits.ring_cycle_state = true
		intrinsics.volatile_store(&operational_registers.command_ring_control, command_control)

		xhci_device.command_ring_mem = command_page_pair
		usb_page_size := registers.page_size == 0 ? 0 : intrinsics.count_trailing_zeros(registers.page_size)
		// dcbaap is a pointer to an array of up to 256 pointers (2048B max) to device context objects. 1 slot is reserved for scratch.
		// device contexts are each 32x32 = 1024 bytes. the scratchpad pointer array is in the worst case, 2 pages on its own.
		pointers_count := u64(max_slots) + 1
		device_context_objects_allocation_size_log2 :u64= 63 - intrinsics.count_leading_zeros(3 + 2 * ((pointers_count + 2) / 4))
		device_context_block := allocate_virtual_physical_pair(device_context_objects_allocation_size_log2) or_else panic("error allocating objects for USB")
		for i in 0..<uintptr(1<<device_context_objects_allocation_size_log2) {
			page, paging_success, page_existed = insert_new_page(device_context_block.virtual.uintptr + 0x1000 * i, device_context_block.physical.uintptr + 0x1000 * i, .UNCACHEABLE, false, false)
			assert(paging_success && !page_existed)
		}
		intrinsics.mem_zero(device_context_block.virtual.rawptr, (1<<device_context_objects_allocation_size_log2) * 4096)

		dcbaap := allocate_virtual_physical_pair(0) or_else panic("error allocating dcbaap for USB")
		page, paging_success, page_existed = insert_new_page(dcbaap.virtual.uintptr, dcbaap.physical.uintptr, .UNCACHEABLE, false, false)
		assert(paging_success && !page_existed)
		intrinsics.mem_zero(dcbaap.virtual.rawptr, 0x1000)

		xhci_device.dcbaap = dcbaap
		device_context_pointers := slice.from_ptr(cast(^u64)dcbaap.virtual.rawptr, 256)
		for slot_number in 0..<pointers_count {
			if slot_number == 0 {
				// first 2 pages for the scratchpad pointer array
				device_context_pointers[slot_number] = device_context_block.physical.u64
			} else {
				// remaining pages starting at 0x2000 hold device context pointers
				device_context_pointers[slot_number] = device_context_block.physical.u64 + ((slot_number + 7) * 1024)
			}
		}

		num_scratchpad_pages := (xhci_config.hcs_params_2.max_scratchpad_buffers_high << intrinsics.type_field_bit_size(type_of(xhci_config.hcs_params_2), "max_scratchpad_buffers_low")) + xhci_config.hcs_params_2.max_scratchpad_buffers_low
		scratchpad_pointers := cast(^[1024]rawptr)device_context_block.virtual.rawptr
		device_context_objects := (cast([^]UsbDeviceContext)(device_context_block.virtual.uintptr + 0x2000))[:max_slots]
		for i in 0..<uintptr(num_scratchpad_pages) {
			scratch_pad := allocate_virtual_physical_pair(u64(usb_page_size)) or_else panic("failed to allocate scratch pad for USB")
			for page_num in 0..<uintptr(1 << usb_page_size) {
				page_ptr := scratch_pad.virtual.uintptr + page_num * 0x1000
				page, paging_success, page_existed = insert_new_page(page_ptr, scratch_pad.physical.uintptr + page_num * 0x1000, .WRITE_THROUGH, false, false)
				assert(paging_success && !page_existed)
				intrinsics.mem_zero(rawptr(page_ptr), 0x1000)
				intrinsics.atomic_thread_fence(.Seq_Cst)
				// The scratchpad buffers don't need to remain host visible
				// I know I'm leaking page tables if any were allocated to handle this. We'll see later if that matters
				page.present = false
				intrinsics.atomic_thread_fence(.Seq_Cst)
				flush_tlb(rawptr(page_ptr))
			}
			page_allocator.free_2_exp_n_pages(&kallocator_globals._kernel_virtual_page_tree, scratch_pad.virtual.rawptr, u64(usb_page_size)) or_else panic("error freeing virtual range in USB")
			scratchpad_pointers[i] = scratch_pad.physical.rawptr
		}
		// the low 6 bits of dcbaap are reserved 0. That's fine because this is page aligned and the low 12 bits are all 0
		intrinsics.volatile_store(&operational_registers.dcbaap.address, dcbaap.physical.rawptr)

		max_event_ring_table_entries := u64(1) << xhci_config.hcs_params_2.event_ring_segment_table_max

		assert(xhci_config.hcs_params_1.max_interrupters >= 1 && xhci_config.hcs_params_1.max_interrupters <= 1024)
		interrupters := runtime_registers.interrupter_register_sets[:xhci_config.hcs_params_1.max_interrupters]
		
		// for now let's only support one interrupter and one segment. TODO: possibly more than just that.
		event_ring_mem := allocate_virtual_physical_pair(4) or_else panic("failed to allocate USB event ring")
		for i in 0..<uintptr(16) {
			page, paging_success, page_existed = insert_new_page(event_ring_mem.virtual.uintptr + i * 0x1000, event_ring_mem.physical.uintptr + i * 0x1000, .UNCACHEABLE, false, false)
			assert(paging_success && !page_existed)
		}
		intrinsics.mem_zero(event_ring_mem.virtual.rawptr, 0x10000)
		event_ring := slice.reinterpret([]UsbTRB, slice.bytes_from_ptr(event_ring_mem.virtual.rawptr, 0x10000))
		xhci_device.event_ring_mem = event_ring_mem
		// the dcbaap only used half of its allocation so might as well use the rest for the event ring segment table?
		erstba := rawptr(dcbaap.physical.uintptr + 2048)
		event_ring_segment_table := slice.reinterpret([]UsbEventRingSegmentTableEntry, slice.bytes_from_ptr(rawptr(dcbaap.virtual.uintptr + 2048), 2048))
		// technically some of these memory regions like the event ring segment table don't need volatile stores because it's not a motherboard controlled MMIO region, but for consistency
		intrinsics.volatile_store(&interrupters[0].iman, {interrupt_enable = false})
		intrinsics.volatile_store(&interrupters[0].imod, {interrupter_moderation_interval = 4000}) // ~1ms
		intrinsics.volatile_store(&event_ring_segment_table[0].ring_segment_base_address, event_ring_mem.physical.rawptr)
		intrinsics.volatile_store(&event_ring_segment_table[0].ring_segment_size, {rss = 4096})
		intrinsics.volatile_store(&interrupters[0].ersts, {event_ring_segment_table_size = 1})
		intrinsics.volatile_store(&interrupters[0].erdp, {event_ring_dequeue_pointer = event_ring_mem.physical.rawptr})
		intrinsics.volatile_store(&interrupters[0].erstba, {event_ring_segment_table_base_address = erstba})
		xhci_device.command_ring_cycle_state = true
		xhci_device.command_ring = command_trbs
		// NO OP test
		intrinsics.volatile_store(&operational_registers.usb_command, XHCI_OperationalCommandRegister{
			run_stop = true,
			interrupt_enable = false,
		})
		for intrinsics.volatile_load(&operational_registers.usb_status).halted {
			pause()
		}
		wait_for_ready(&operational_registers.usb_status)

		nop: UsbTRB
		nop.no_op.high.interrupter_target = 0
		nop.no_op.high.cycle = xhci_device.command_ring_cycle_state
		nop.no_op.high.interrupt_on_completion = false
		nop.no_op.high.type = .NO_OP_COMMAND
		port_slc := (cast([^]UsbPortControl)(operational_addr + 0x400))[:xhci_config.hcs_params_1.max_ports]
		xhci_device.port_control = port_slc
		xhci_device.interrupters = interrupters
		xhci_device.event_ring_index = 1
		xhci_device.event_ring = event_ring
		xhci_device.event_ring_cycle_state = true
		usb_issue_trb(&xhci_device, nop)

		// while that is processing the TRB, let's read the extended capabilities
		xhci_device.port_info = make([]UsbPortInfo, xhci_config.hcs_params_1.max_ports)
		extended_cap_addr = base_addr
		extended_caps_next_offset = uintptr(xhci_config.hccparams1.xhci_extended_capabilities_pointer) * 4
		for extended_caps_next_offset != 0 {
			extended_cap_addr = extended_cap_addr + extended_caps_next_offset
			ensure_mmio_addr_range_is_noncacheable(extended_cap_addr, 4)
			extended_cap_header :XHCI_ExtendedCapabilityPointer= intrinsics.volatile_load(cast(^XHCI_ExtendedCapabilityPointer)extended_cap_addr)
			screenlogf("EXTENDED CAP %v\n", extended_cap_header.capability_id)
			#partial switch extended_cap_header.capability_id {
				case .SUPPORTED_PROTOCOL:
					ensure_mmio_addr_range_is_noncacheable(extended_cap_addr, size_of(XHCI_ExtendedCapabilitySupportedProtocol))
					caps := load_by_volatile_cints(cast(^XHCI_ExtendedCapabilitySupportedProtocol)extended_cap_addr)
					screenlogf("supported protocol %02x.%02x '%04s'\n  offset=%d, count=%d. speed counts=%d\n",
						caps.major_revision_bcd, caps.minor_revision_bcd, transmute([4]u8)caps.name_string, caps.compatible_port_offset, caps.compatible_port_count,
						caps.protocol_speed_id_count)
					speeds := slice.from_ptr(
						cast([^]XHCI_ExtendedCapabilitySupportedProtocol_SpeedId)(extended_cap_addr + size_of(XHCI_ExtendedCapabilitySupportedProtocol)),
						int(caps.protocol_speed_id_count)
					)
					for ind in 0..<caps.compatible_port_count {
						xhci_device.port_info[int(caps.compatible_port_offset) - 1 + int(ind)] = {
							supported_protocol = caps,
							speeds = speeds
						}
					}
					ensure_mmio_addr_range_is_noncacheable(uintptr(raw_data(speeds[:])), len(slice.to_bytes(speeds)))
					if caps.protocol_speed_id_count != 0 {
						for speed_id_index in 0..<caps.protocol_speed_id_count {
							speed_id_ptr := extended_cap_addr + size_of(XHCI_ExtendedCapabilitySupportedProtocol) + 4 * uintptr(speed_id_index)
							speed_id :XHCI_ExtendedCapabilitySupportedProtocol_SpeedId = intrinsics.volatile_load(cast(^XHCI_ExtendedCapabilitySupportedProtocol_SpeedId)speed_id_ptr)
							screenlogf("    speed id %d. speed=%d%v, psi=%v, duplex=%v, link=%v\n", speed_id.protocol_speed_id_value, speed_id.speed_id_mantissa, speed_id.protocol_speed_id_exponent, speed_id.psi_type, speed_id.duplex, speed_id.link_protocol)
						}
					}
			}
			extended_caps_next_offset = uintptr(extended_cap_header.next_pointer) * 4
		}

		// the command queue should start running. On hardware this sets the command_ring_running bit, QEMU does not emulate this correctly. https://gitlab.com/qemu-project/qemu/-/work_items/5305
		SKIP_USB3_CRR_CHECK :: #config(SKIP_USB3_CRR_CHECK, true)
		when !SKIP_USB3_CRR_CHECK {
			for {
				cc := intrinsics.volatile_load(&operational_registers.command_ring_control)
				if cc.bits.command_ring_running {
					break
				}
				pause()
			}
		}
		// Instead wait for the NOP to succeed
		for {
			event :UsbTRB= intrinsics.volatile_load(&event_ring[0])
			if event.command_completion.type == .COMMAND_COMPLETION_EVENT && event.command_completion.cycle == xhci_device.event_ring_cycle_state {
				screenlogf("NOP [EVTRB] %v\n", event.command_completion)
				intrinsics.volatile_store(&interrupters[0].erdp, {event_ring_dequeue_pointer = xhci_device.event_ring_mem.physical.rawptr})
				break
			}
			pause()
		}
	}
}

usb_poll :: proc(controller: ^UsbController) {
	read_trbs: [dynamic; 32]UsbTRB
	for i in 0..<cap(read_trbs) {
		erdp := &controller.event_ring[controller.event_ring_index]
		event :UsbTRB
		// The cycle state bit is in the high half. if we read low first, we could get a partial read.
		event.no_op.high = intrinsics.volatile_load(&erdp.no_op.high)
		event.no_op.low = intrinsics.volatile_load(&erdp.no_op.low)
		// kprintfln_exclusive("%v - %v", event.command_completion, controller.event_ring_index)
		if event.no_op.cycle == controller.event_ring_cycle_state {
			append(&read_trbs, event)
			intrinsics.volatile_store(&controller.interrupters[0].erdp, {event_ring_dequeue_pointer = rawptr(
				controller.event_ring_mem.physical.uintptr + uintptr(controller.event_ring_index * size_of(UsbTRB))
			)})
			if event.no_op.type == .PORT_STATUS_CHANGE_EVENT {
				screenlogf("[EVTRB] %v\n", event.port_status_change)
			} else if event.no_op.type == .NO_OP_COMMAND {
				screenlogf("[EVTRB] %v\n", event.no_op)
			} else if event.no_op.type == .COMMAND_COMPLETION_EVENT {
				screenlogf("[EVTRB] %v\n", event.command_completion)
				trb_ptr := uintptr(event.command_completion.command_trb_pointer)
				command_queue_base := controller.command_ring_mem.physical.uintptr
				if trb_ptr >= command_queue_base && (trb_ptr - command_queue_base) % size_of(UsbTRB) == 0 && (trb_ptr - command_queue_base)/size_of(UsbTRB) < uintptr(len(controller.command_ring)) {
					controller.command_ring_dequeue_index = (int(trb_ptr - command_queue_base)/size_of(UsbTRB) + 1) % len(controller.command_ring)
				}
			} else {
				screenlogf("[EVTRB IDK] %v\n", event.no_op)
			}
			controller.event_ring_index += 1
			if controller.event_ring_index == len(controller.event_ring) {
				controller.event_ring_index = 0
				controller.event_ring_cycle_state = !controller.event_ring_cycle_state
			}
		} else {
			break
		}
	}
	for &port_addr, port_index in controller.port_control {
		port :UsbPortControl= load_by_volatile_cints(&port_addr)
		port_number := port_index + 1
		port_meta := &controller.port_info[port_index]
		portsc := port.portsc.portsc_gent

		
		if portsc.connect_status_change {
			// Either the port got disconnected, or it cycled from disconnected to connected since the last time we've checked
			// Or state_machine is UNKNOWN and this could be an initial attach.
			// tear down the existing context for that port and rebuild it
			screenlogf("[USB] change detected %d\n", port_number)
			ack_change := UsbPortStatusAndControl{ connect_status_change = true, port_power = true }
			if port_meta.state_machine == .CONNECTED_PENDING_RESET {
				intrinsics.volatile_store(&port_addr.portsc.portsc, ack_change)
				port = load_by_volatile_cints(&port_addr)
				portsc = port.portsc.portsc_gent
			} else {
				port_meta.state_machine = .DISCONNECTED
				// It may change one or multiple times. the state of portsc might be stale, but at least it's consistent after this and `connect_status_change` is reset.
				for portsc.connect_status_change {
					intrinsics.volatile_store(&port_addr.portsc.portsc, ack_change)
					port = load_by_volatile_cints(&port_addr)
					portsc = port.portsc.portsc_gent
				}
			}
		}
		switch port_meta.state_machine {
			case .UNKNOWN:
				port_meta.state_machine = .DISCONNECTED
			case .DISCONNECTED:
				if portsc.current_connect_status {
					reset := UsbPortStatusAndControl{ port_reset = true, port_power = true }
					intrinsics.volatile_store(&port_addr.portsc.portsc, reset)
					screenlogf("[USB] Connection detected. initiating reset %d.\n", port_number)
					port_meta.state_machine = .CONNECTED_PENDING_RESET
				}
			case .CONNECTED_PENDING_RESET:
				if portsc.current_connect_status && portsc.port_read_enabled_write_disable && !portsc.port_reset {
					ack_reset := UsbPortStatusAndControl{ port_reset_change = true, port_power = true }
					intrinsics.volatile_store(&port_addr.portsc.portsc, ack_reset)
					port = load_by_volatile_cints(&port_addr)
					portsc = port.portsc.portsc_gent
					port_meta.state_machine = .CONNECTED
					speed_index := portsc.port_speed
					// fallback chain: speeds list -> default speeds -> undefined (-1)
					port_meta.reported_speed_rx = -1
					port_meta.reported_speed_tx = -1
					@(static)
					GEN_T_DEFAULT_SYMMETRIC_SPEEDS: [16]int = {
						0 = -1,
						1 = 10_000_000_000,
						2 = 20_000_000_000,
						3 = 40_000_000_000,
						4 = 80_000_000_000,
						5..=15 = -1,
					}
					@(static)
					GEN_T_DEFAULT_RX_SPEEDS: [16]int = {
						0..=4 = -1,
						5 = 40_000_000_000,
						6 = 80_000_000_000,
						7 = 40_000_000_000,
						8 = 120_000_000_000,
						9..=15 = -1,
					}
					@(static)
					GEN_T_DEFAULT_TX_SPEEDS: [16]int = {
						0..=4 = -1,
						5 = 80_000_000_000,
						6 = 40_000_000_000,
						7 = 120_000_000_000,
						8 = 40_000_000_000,
						9..=15 = -1,
					}
					@(static)
					DEFAULT_SPEED_USB_2_OR_3: [16]int = {
						0 = -1,
						1 = 12_000_000,
						2 = 1_500_000,
						3 = 480_000_000,
						4 = 5_000_000_000,
						5 = 10_000_000_000,
						// these two are 2X. Do I need to account for that? idk
						6 = 5_000_000_000,
						7 = 10_000_000_000,
						8..=15 = -1,
					}
					if len(port_meta.speeds) == 0 {
						port_meta.reported_speed_rx = DEFAULT_SPEED_USB_2_OR_3[speed_index]
						port_meta.reported_speed_tx = DEFAULT_SPEED_USB_2_OR_3[speed_index]
						if "USB " == transmute([4]u8)port_meta.supported_protocol.name_string && port_meta.supported_protocol.major_revision_bcd == 0x04 {
							if speed_index <= 4 {
								port_meta.reported_speed_rx = GEN_T_DEFAULT_SYMMETRIC_SPEEDS[speed_index]
								port_meta.reported_speed_tx = GEN_T_DEFAULT_SYMMETRIC_SPEEDS[speed_index]
							} else {
								port_meta.reported_speed_rx = GEN_T_DEFAULT_RX_SPEEDS[speed_index]
								port_meta.reported_speed_tx = GEN_T_DEFAULT_TX_SPEEDS[speed_index]
							}
						}
					} else do for speed in port_meta.speeds {
						if speed.protocol_speed_id_value == speed_index {
							reported_speed := int(speed.speed_id_mantissa) * (
								speed.protocol_speed_id_exponent == .bPS ? 1
								: speed.protocol_speed_id_exponent == .KbPS ? 1_000
								: speed.protocol_speed_id_exponent == .MbPS ? 1_000_000
								: 1_000_000_000
							)
							if speed.psi_type == .ASYMMETRIC_RX || speed.psi_type == .SYMMETRIC {
								port_meta.reported_speed_rx = reported_speed
							}
							if speed.psi_type == .ASYMMETRIC_TX || speed.psi_type == .SYMMETRIC {
								port_meta.reported_speed_tx = reported_speed
							}
						}
					}
					screenlogf("[USB] Reset succeeded %d. TX=%d RX=%d\n", port_number, port_meta.reported_speed_tx, port_meta.reported_speed_rx)
				} else {
					port_meta.timeout_counter += 1
					if port_meta.timeout_counter == 500 {
						port_meta.timeout_counter = 0
						port_meta.state_machine = .DISCONNECTED
					}
				}
			case .BAD:
			case .CONNECTED:
				enable_slot := UsbTRB {enable_slot = { type = .ENABLE_SLOT_COMMAND } }
				if command_addr, ok := usb_issue_trb(controller, enable_slot); ok {
					port_meta.listening_addr = command_addr
					port_meta.state_machine = .WAITING_FOR_ENABLE_SLOT
					screenlogf("port %d listening to %x\n", port_number, port_meta.listening_addr)
				} else {
					// command ring is full. we'll try again on the next poll.
				}
			case .WAITING_FOR_ENABLE_SLOT:
				for event_trb in read_trbs {
					if event_trb.command_completion.type == .COMMAND_COMPLETION_EVENT {
						if event_trb.command_completion.command_trb_pointer == port_meta.listening_addr {
							slot := event_trb.command_completion.slot_id
							screenlogf("port %d @ slot %d\n", port_number, slot)
							port_meta.listening_addr = 0
							port_meta.state_machine = .BAD
						}
					}
				}
		}
	}
}

// assuming all incoming trbs are chained to the next except for the last one
usb_issue_trb :: proc(controller: ^UsbController, trd: ..UsbTRB) -> (first_trb_physptr: uintptr, success: bool) {
	cycle_state := controller.command_ring_cycle_state
	enqueue := controller.command_ring_enqueue_index
	first_trb := trd[0]
	first_trb.no_op.cycle = cycle_state
	ring_size := len(controller.command_ring)
	if controller.command_ring == nil {
		kprintfln_exclusive("error: using a USB controller before it is initialized")
		return 0, false
	}
	dequeue := controller.command_ring_dequeue_index
	trbs_needed := len(trd) + (enqueue + len(trd) >= ring_size ? 1 : 0)
	// dumb check. optimize it if you want
	for trb_index in 0..<trbs_needed {
		if dequeue == (enqueue + trb_index + 1) % ring_size {
			return 0, false
		}
	}
	first_command_index: int
	ending_enqueue := (enqueue + trbs_needed) % ring_size
	for trb, trb_index in trd {
		trb := trb
		enqueue_pointer := &controller.command_ring[enqueue]
		if enqueue == ring_size - 1 {
			link_trb: UsbTRB
			link_trb.link.type = .LINK
			link_trb.link.chain = trb_index != 0
			link_trb.link.cycle = cycle_state
			link_trb.link.toggle_cycle = true
			link_trb.link.interrupter_target = 0
			link_trb.link.ring_segment_pointer = &controller.command_ring[0]
			intrinsics.volatile_store(&enqueue_pointer.no_op.low, link_trb.no_op.low)
			intrinsics.volatile_store(&enqueue_pointer.no_op.high, link_trb.no_op.high)
			enqueue = 0
			enqueue_pointer := &controller.command_ring[enqueue]
			cycle_state = !cycle_state
		}
		trb.no_op.cycle = cycle_state
		// activate the first TRB of a chain last by inverting its cycle bit then setting it later
		if trb_index == 0 {
			trb.no_op.cycle = !cycle_state
			first_trb.no_op.cycle = cycle_state
			first_command_index = enqueue
		}
		intrinsics.volatile_store(&enqueue_pointer.no_op.low, trb.no_op.low)
		intrinsics.volatile_store(&enqueue_pointer.no_op.high, trb.no_op.high)
		enqueue += 1
	}
	intrinsics.volatile_store(&controller.command_ring[first_command_index].no_op.high, first_trb.no_op.high)
	controller.command_ring_cycle_state = cycle_state
	controller.command_ring_enqueue_index = enqueue
	// ring the doorbell
	intrinsics.volatile_store(&controller.doorbell_registers.doorbell[0], UsbDoorbellRegister{target = 0})
	return controller.command_ring_mem.physical.uintptr + uintptr(first_command_index * size_of(UsbTRB)), true
}

ensure_mmio_addr_range_is_noncacheable :: proc (start: uintptr, #any_int size: uintptr) {
	index := start >> 12
	if size == 0 do return
	end_index := (start + size - 1) >> 12
	for i := index; i <= end_index; i += 1 {
		addr := i << 12
		assert(addr < (1<<33))
		page_lv_1, success, existed := insert_new_page(addr, addr, .UNCACHEABLE, false, false)
		assert(existed || success)
		if existed {
			page_lv_1.pat, page_lv_1.write_through, page_lv_1.cache_disable = cache_bools(.UNCACHEABLE)
			flush_tlb(rawptr(addr))
		}
	}
}

load_by_volatile_cints :: proc(source: ^$T) -> T where size_of(T)%4 == 0 {
	result: T
	for offset in 0..<(size_of(T) / 4) {
		dest := transmute(^u32)(uintptr(&result) + uintptr(offset * 4))
		dest^ = intrinsics.volatile_load(transmute(^u32)(uintptr(source) + uintptr(offset * 4)))
	}
	return result
}

wait_for_ready :: proc(status: ^XHCI_OperationalStatusRegister) {
	for intrinsics.volatile_load(status).controller_not_ready {
		pause()
	}
}
