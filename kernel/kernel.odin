package kernel

import "core:slice"
import "core:mem"
import "base:runtime"
import "base:intrinsics"
import "core:fmt"
import "../page_allocator"

BIOS_COLOR :: bit_field u8 {
	foreground: u8 | 4,
	background: u8 | 4,
}
BIOS_COLOR_WHITE :: BIOS_COLOR{foreground = 15}
BIOS_CHAR :: struct {
	char: u8,
	color: BIOS_COLOR,
}
BIOS_PIXELS : ^[2000]BIOS_CHAR = auto_cast uintptr(0xB8000)
kernel_min_addr :: uintptr(0x100000)

RealmodeFarPointer :: struct {
	offset: u16,
	segment: u16,
}

far_pointer_to_ptr :: proc(farptr: RealmodeFarPointer) -> rawptr {
	return rawptr(uintptr(farptr.offset) + uintptr(farptr.segment) * 16)
}

VBE_CONTROLLER_INFO :: struct #packed {
	signature: [4]u8,
	version: u16,
	oem_string_ptr: RealmodeFarPointer,
	capabilitiews: [4]u8,
	video_mode_ptr: RealmodeFarPointer,
	total_memory: u16,
	oem_software_rev: u16,
	oem_vendor_name_ptr,
	oem_product_name_ptr,
	oem_product_rev_ptr: RealmodeFarPointer,
	reserved: [222]u8,
	oem_data: [256]u8,
}
#assert(size_of(VBE_CONTROLLER_INFO) == 512)

VBE_MODE_INFO_BLOCK :: struct #packed {
	mode_attributes: u16,
	win_a_attributes: u8,
	win_b_attributes: u8,
	win_granularity: u16,
	win_size: u16,
	win_a_segment: u16,
	win_b_segment: u16,
	win_func_ptr: u32,
	bytes_per_scanline: u16,
	x_resolution: u16,
	y_resolution: u16,
	x_char_size, y_char_size: u8,
	number_of_planes: u8,
	bits_per_pixel: u8,
	number_of_banks: u8,
	memory_model: u8,
	bank_size: u8,
	number_of_image_pages: u8,
	reserved: u8,
	direct_color_red_mask_size: u8,
	direct_color_red_field_pos: u8,
	direct_color_green_mask_size: u8,
	direct_color_green_field_pos: u8,
	direct_color_blue_mask_size: u8,
	direct_color_blue_field_pos: u8,
	reserved_mask_size: u8,
	reserved_field_pos: u8,
	direct_color_mode_info: u8,
	phys_base_pointer: u32,
	off_screen_mem_offset: u32,
	off_screen_mem_size: u16,
	reserved_remainder: [206]u8,
}
#assert(size_of(VBE_MODE_INFO_BLOCK) == 256)


AddressRangeType :: enum u32 {
	MEMORY = 1,
	RESERVED,
	ACPI_RECLAIM,
	NVS,
	UNUSABLE,
	DISABLED,
	PERSISTENT,
	// OEM_DEFINED = 12,
}
AddressRangeTypeString: [AddressRangeType]string = {
	.MEMORY = "MEMORY",
	.RESERVED = "RESERVED",
	.ACPI_RECLAIM = "ACPI_RECLAIM",
	.NVS = "NVS",
	.UNUSABLE = "UNUSABLE",
	.DISABLED = "DISABLED",
	.PERSISTENT = "PERSISTENT",
}

AddressRange :: struct #packed {
	recordSize: u64,
	addr: rawptr,
	length: u64,
	type: AddressRangeType,
	extended_attributes: bit_field u32 {
		reserved_one: u8 | 1,
		reserved_zero: u8 | 2,
		addr_range_error_log: bool | 1,
		_reserved: u32 | 28
	}
}
// these are assigned by the bootloader. Trust the process.
vbe_ptr: ^VBE_CONTROLLER_INFO = auto_cast uintptr(0x500)
vbe_mode_info: ^VBE_MODE_INFO_BLOCK = auto_cast uintptr(0x700)
address_range_table: ^[1024]AddressRange = auto_cast uintptr(0x7E00)
base_page_table_root: ^PageMapLevel4

COM1_PORT :: 0x3f8

init_serial :: proc "contextless" () -> (success: bool) {
	out_byte(COM1_PORT + 1, 0x00)
	out_byte(COM1_PORT + 3, 0x80)
	out_byte(COM1_PORT + 0, 0x03)
	out_byte(COM1_PORT + 1, 0x00)
	out_byte(COM1_PORT + 3, 0x03)
	out_byte(COM1_PORT + 2, 0xC7)
	out_byte(COM1_PORT + 4, 0x0B)
	out_byte(COM1_PORT + 4, 0x1E)
	out_byte(COM1_PORT + 0, 0xAE)
	for i := 0; i < 10000; i += 1 {
		if (in_byte(COM1_PORT + 5) & 1) != 0 {
			if in_byte(COM1_PORT + 0) != 0xAE {
				out_byte(COM1_PORT + 4, 0x00)
				return false
			}
			out_byte(COM1_PORT + 4, 0x0F)
			return true
		}
		pause()
	}
	// Timeout: disable UART interrupts and leave loopback mode.
	out_byte(COM1_PORT + 4, 0x00)
	return false
}

serial_read_byte :: proc "contextless" () -> (value: u8, success: bool) {
	if (in_byte(COM1_PORT + 5) & 0x01) == 0 {
		return 0, false
	}
	return in_byte(COM1_PORT + 0), true
}

serial_write_byte :: proc "contextless" (value: u8) -> (success: bool) {
	if (in_byte(COM1_PORT + 5) & 0x20) == 0 {
		return false
	}
	out_byte(COM1_PORT + 0, value)
	return true
}

kprint_u :: proc "contextless" (uval: uint) {
	uval := uval
	buf: [24]u8
	ind := 23
	buf[ind] = '0'
	for ind > 0 {
		a := uval / 10
		b := u8(uval % 10)
		buf[ind] = '0' + b
		uval = a
		if uval == 0 {
			break
		}
		ind -= 1
	}
	
	kprint_s(buf[ind:])
}

kprint_i :: proc "contextless" (i: int) {
	uval := uint(i)
	if i < 0 {
		serial_write_byte('-')
		uval = 0 - uval
	}
	kprint_u(uval)
}
kprint_s :: proc {
	kprint_bytes,
	kprint_string
}
kprint_cstring :: proc "contextless" (s: cstring) {
	ptr := cast([^]u8)s
	for ptr[0] != 0 {
		serial_write_byte(ptr[0])
		ptr = ptr[1:]
	}
}
kprint_bytes :: proc "contextless" (s: []u8) {
	for c in s {
		serial_write_byte(c)
	}
}
kprint_string :: proc "contextless" (s: string) {
	kprint_bytes(transmute([]u8)s)
}
kprint_bool :: proc "contextless" (s: bool) {
	if(s) {
		kprint_s("true")
	} else {
		kprint_s("false")
	}
}
kprint_addr :: proc "contextless" (s: rawptr) {
	val:u64 = u64(uintptr(s))
	kprint_s("0x")
	for shift :uint= 60; shift < 64; shift -= 4 {
		nibble := u8((val >> shift) & 0x0f)
		if nibble < 10 {
			serial_write_byte('0' + nibble)
		} else {
			serial_write_byte('A' + nibble - 10)
		}
	}
}

kprint_u8h :: proc "contextless" (val: u8Hex) {
	val:u8 = u8(val)
	kprint_s("0x")
	for shift :uint= 4; shift < 64; shift -= 4 {
		nibble := u8((val >> shift) & 0x0f)
		if nibble < 10 {
			serial_write_byte('0' + nibble)
		} else {
			serial_write_byte('A' + nibble - 10)
		}
	}
}

u8Hex :: distinct u8
Whatever :: union{int, u64, uint, i16, uintptr, string, bool, rawptr, u32, i32, u8, u16, []u8, cstring, u8Hex}
kprint :: proc "contextless" (args: ..Whatever) {
	x := [4]u8{}
	g := x[:1]
	g[0] = 34
	for arg, ind in args {
		switch val in arg {
			case cstring:
				kprint_cstring(val)
			case uintptr:
				kprint_addr(rawptr(val))
			case rawptr:
				kprint_addr(val)
			case bool:
				kprint_bool(val)
			case uint:
				kprint_u(val)
			case u32:
				kprint_u(uint(val))
			case u16:
				kprint_u(uint(val))
			case u8:
				kprint_u(uint(val))
			case u64:
				kprint_u(uint(val))
			case int:
				kprint_i(val)
			case i32:
				kprint_i(int(val))
			case i16:
				kprint_i(int(val))
			case string:
				kprint_s(val)
			case []u8:
				kprint_s(val)
			case u8Hex:
				kprint_u8h(val)
			case:
				kprint_string("<unhandled typeid>")
		}
	}
}

kprint_lock: RecursiveSpinlock
kprintfln_exclusive :: proc(format: string, args: ..any) {
	text := fmt.aprintfln(format,..args)
	kprint_exclusive(text)
	delete(text)
}
kprint_exclusive :: proc "contextless" (args: ..Whatever) {
	recursive_spin_lock_guard(&kprint_lock)
	kprint(..args)
}

// we start with the first 256MiB identity mapped via 128 x 2Mib large pages
// our stack can start at the end of that.

// NOLOAD memory: the linker reserves this range after BSS without writing its
// zero-filled contents into the boot image. Static reservations initialize
// their own objects; stack bytes are written before they are read.
@(link_section = ".kheap")
kheap: [0x8000000]u8

kernel_heap_metadata : struct {
	//offset into the kheap after which ordinary allocations can be made
	reserved_static: uintptr,
}

static_heap_mutex: Spinlock
kernel_heap_finalized: bool = false
// Reserves an aligned, non-freeing region for kernel structures that need a
// stable address for the lifetime of the kernel.
// Once the flag `kernel_heap_finalized` is true, we can't call this anymore.
heap_reserve_static :: proc "contextless" (#any_int size, alignment: uintptr, lock_held: bool = false) -> (memory: rawptr, success: bool) {
	if !lock_held do spin_lock(&static_heap_mutex)
	defer if !lock_held do spin_unlock(&static_heap_mutex)
	if(kernel_heap_finalized) {
		kprint("panic: kernel heap is in a bad state\n")
		hcf()
	}
	if size == 0 || alignment == 0 || (alignment & (alignment - 1)) != 0 {
		return nil, false
	}
	used := uintptr(kernel_heap_metadata.reserved_static)
	heap_size := uintptr(len(kheap))
	if used > heap_size {
		return nil, false
	}
	if alignment - 1 > heap_size - used {
		return nil, false
	}
	aligned_offset := (used + alignment - 1) & ~(alignment - 1)
	if size > heap_size || aligned_offset > heap_size - size {
		return nil, false
	}
	end := aligned_offset + size
	kernel_heap_metadata.reserved_static = end
	base := transmute(uintptr)&kheap[0]
	memory = rawptr(base + aligned_offset)
	success = true
	memfill_u8(memory, 0, auto_cast size)
	return
}

serial_logger : runtime.Logger = {
	data = nil,
	lowest_level = .Debug,
	options = {},
	procedure = proc(data: rawptr, level: runtime.Logger_Level, text: string, options: runtime.Logger_Options, location := #caller_location) {
		if .Procedure in options {
			kprint(location.file_path,":",location.line,":",location.column," ")
		}
		kprint(text)
		kprint("\n")
	}
}

kernel_default_context: runtime.Context

@(export)
sink: rawptr

@(rodata, private="file")
_rodata_placeholder := 3

@(link_section=".volatile_super")
volatile_superpage: struct #align(1 << 21) #raw_union {
	components: struct {
		sata_reserved: [0x4000]u8,
		usb_reserved: [0xFC][0x1000]u8,
	},
	bytes: [2097152]u8,
}
#assert(align_of(type_of(volatile_superpage)) == size_of(volatile_superpage))

plain_ram_memory_ranges: [dynamic; 1024][]u8
kernel_usable_virtual_memory_ranges: [dynamic; 1024][]u8


@(export, link_name="kmain", link_section=".text.kmain")
kmain :: proc "contextless" () {
	//enable SSE
	(asm() [#volatile, #clobber memory, #clobber %rdx] {
		// set bits in CR4 to enable SSE instructions
		mov %rdx, %cr4
		or %rdx, 1536
		mov %cr4, %rdx
	})()
	cpuid := cpuid_01()
	
	context = {}
	context.assertion_failure_proc = debug_proc_hcf
	context.allocator = runtime.panic_allocator()
	context.temp_allocator = runtime.panic_allocator()
	context.logger = serial_logger
	kernel_default_context = context
	init_all_procs()
	slice.sort_by_cmp(all_procs[:], proc(a: KernelProcMetadata, b: KernelProcMetadata) -> slice.Ordering {
		diff := (transmute(i64)a.address) - (transmute(i64)b.address)
		if diff < 0 {
			return .Less
		} else if diff == 0 {
			return .Equal
		} else {
			return .Greater
		}
	})
	
	intrinsics.atomic_store(cast(^int)&sink, intrinsics.atomic_load(&_rodata_placeholder))
	sink = auto_cast usermode_entry
	base_page_table_root = get_page_table_base()
	
	sata_globals = {}
	disable_interrupts()
	// reading the rtc takes a while because we need to wait ~1s for the update cycle.
	// we could make this async, but for now just commenting it out.
	// boot_time := read_rtc()
	
	if init_serial() {
		BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'Y'}
	} else {
		BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'N'}
	}

	assert(cpuid.supports_x2_apic, "this OS only supports x2 apic")
	temporaries_buffer, temporaries_buffer_ok := heap_reserve_static(8192,4096)
	assert(temporaries_buffer_ok)
	temp_buffer := (cast([^]u8)temporaries_buffer)[:8192]
	// kprint(fmt.bprintfln(temp_buffer, "%#v", cpuid))
	init_x2_apic(temp_buffer)

	BIOS_PIXELS[5] = {color = BIOS_COLOR_WHITE, char = 'Y'}

	#assert(offset_of(VBE_CONTROLLER_INFO, video_mode_ptr) == 14)
	video_mode_ids := cast([^]i16)far_pointer_to_ptr(vbe_ptr.video_mode_ptr)
	mode_info_slots := cast([^]VBE_MODE_INFO_BLOCK)uintptr(0xFE00)
	for mode_index in 0..<256 {
		mode_id := video_mode_ids[mode_index]
		if mode_id == -1 do break
		mode_info := mode_info_slots[mode_index]
	}

	kprint_exclusive("selected mode = ", vbe_mode_info.bits_per_pixel, "bpp, ", vbe_mode_info.x_resolution, " x ", vbe_mode_info.y_resolution, " px\n")
	kprint_exclusive("red field = ", vbe_mode_info.direct_color_red_field_pos, " mask = ", vbe_mode_info.direct_color_red_mask_size, "\n")
	kprint_exclusive("green field = ", vbe_mode_info.direct_color_green_field_pos, " mask = ", vbe_mode_info.direct_color_green_mask_size, "\n")
	kprint_exclusive("blue field = ", vbe_mode_info.direct_color_blue_field_pos, " mask = ", vbe_mode_info.direct_color_blue_mask_size, "\n")
	kprint_exclusive("planes count = ", vbe_mode_info.number_of_planes, "\n")
	kprint_exclusive("ptr = ", rawptr(uintptr(vbe_mode_info.phys_base_pointer)), "\n")
	graphics_buffer_extent := uintptr(vbe_mode_info.y_resolution) * uintptr(vbe_mode_info.bytes_per_scanline)
	kprint_exclusive("extent = ", graphics_buffer_extent, "\n")

	write_combining_enabled := false
	// MTTR stuff makes cache configuration simpler, but it's probably too coarse grained to use seriously. It only allows examining individual address bits, and we are limited to some small number of regions.

	// use PAT instead. Luckily the code for PAT is also shorter
	if cpuid.supports_pat {
		// 2*PCD+PWT
		// 4*PAT+2*PCD+PWT
		UNCACHEABLE :: 0
		WRITE_COMBINING :: 1
		WRITE_THROUGH :: 4
		WRITE_PROTECTED :: 5
		WRITE_BACK :: 6
		UNCACHEABLE_MINUS :: 7
		PAT_VAL :: [8] struct {
			type: u8
		}
		pat_msr := transmute(PAT_VAL) read_msr(0x277)
		// make PAT msr entry for just `PAT` bit set write-combining instead of whatever it was.
		pat_msr[4] = {type = WRITE_COMBINING}
		kprint(fmt.bprintfln(temp_buffer, "%v", pat_msr))
		write_msr(0x277, transmute(u64)pat_msr)
		write_combining_enabled = true
	}
	// if I was unable to turn write-combining, we need to disable caching instead.

	// we need to map the graphics buffer before it is usable
	page_index_low := u64(vbe_mode_info.phys_base_pointer) >> 12
	page_index_high := (u64(vbe_mode_info.phys_base_pointer) + u64(graphics_buffer_extent) - 1) >> 12
	for page_index := page_index_low; page_index <= page_index_high; page_index += 1 {
		identity_map_page(page_index, .WRITE_COMBINING)
	}
	mem.zero(&volatile_superpage, size_of(volatile_superpage))

	init_sata()

	// user mode needs access to every level of the page table in order to run. We can keep our identity mapped kernel excluded
	// but the level 4 page table and PDPT need to be user accessible. it doesn't matter if we set the user access bit for non-present entries
	// actual permission checks will happen at level 1 and 2.
	level_4 : ^PageMapLevel4 = get_page_table_base()
	for &entry in level_4.entries {
		entry.allow_user_access = true
		if entry.present {
			level3 := transmute(^PageMapLevel3)(entry.next_level_div_4K << 12)
			for &subentry in level3.entries {
				subentry.large.allow_user_access = true
			}
		}
	}

	kernel_heap_finalized = true

	kernel_heap_range: []u8

	// We've got a couple address ranges we can use as general purpose ram. There's the area between the current kheap offset and the kernel stack (kernel stack is @ 0x10000000 - 16k to 0x10000000)
	// then there's any ram part of that same address range that lies after the kernel stack (0x10000000+)
	// then there's any ram with a higher address that isn't MMIO. (usually going to be above 4GB since there's a hole at 2GB and MMIO is generally mapped toward the end of that range)
	for i := 0; i < 1024 && address_range_table[i].recordSize > 0; i+=1 {
		if address_range_table[i].type == .MEMORY {
			base := uintptr(address_range_table[i].addr)
			length := uintptr(address_range_table[i].length)

			if base <= kernel_min_addr {
				if base + length >= kernel_min_addr {
					// add the remaining kheap
					kheap_dynamic := kheap[kernel_heap_metadata.reserved_static:]
					kheap_unused_base := uintptr(mem.align_forward(raw_data(kheap_dynamic), 4096))
					kernel_heap_range = slice.bytes_from_ptr(auto_cast kheap_unused_base, auto_cast (0x10000000 - 0x10000 - kheap_unused_base))
					// add the space (if any) beyond the kheap
					space_beyond := mem.align_backward_int(int(base + length) - 0x10000000, 4096)
					if space_beyond > 0 {
						append(&plain_ram_memory_ranges, slice.bytes_from_ptr(rawptr(uintptr(0x10000000)), space_beyond))
					} else {
					}
					continue
				} else {
					continue
				}
			}
			// usable memory, just in some other location
			append(&plain_ram_memory_ranges, slice.bytes_from_ptr(auto_cast base, auto_cast length))
		}
	}
	assert(kernel_heap_range != nil)
	init_kernel_allocator(kernel_heap_range)
	fill : u8 = 0x88
	cls({r = fill})
	context.allocator = kallocator_globals.kallocator
	kernel_default_context = context
	kallocator_globals._page_tree = {}
	kallocator_globals._kernel_virtual_page_tree = {}
	spin_lock_proc :: proc(lock: ^rawptr) {
		spin_lock(auto_cast lock)
	}
	spin_unlock_proc :: proc(lock:^rawptr) {
		spin_unlock(auto_cast lock)
	}
	// TODO: for devices that don't support 64 bit DMA and the volatile superpage is too small, we need to reserve ram under 4GiB to allocate for them.
	page_allocator.init_page_allocator(&kallocator_globals._page_tree, plain_ram_memory_ranges[:], spin_lock_proc, spin_unlock_proc)

	// we're giving the kernel a dedicated 4GiB of virtual memory outside its identity mapping.
	virtual_range: [1][]u8 = {slice.bytes_from_ptr(rawptr(uintptr(1 << 32)), 1 << 32)}
	page_allocator.init_page_allocator(&kallocator_globals._kernel_virtual_page_tree, virtual_range[:], spin_lock_proc, spin_unlock_proc)

	kallocator_globals.page_allocator_initialized = true
	rsp := estimate_rsp()
	intel_ehci_xhci_handover()
	init_usb()

	last_reported_tick: u64 = 0

	// wait for the mouse to be set up, then configure the keyboard for scan code set 2. Temporarily disable scancodes so we don't get user input
	for {
		if guard_mouse_kb_io() {
			if (kb_mouse_info.state == .GENERAL_READ || kb_mouse_info.state == .GENERAL_WRITE) && len(kb_mouse_info.command_buffer) == 0 {
				append_fixed_capacity_elems(&kb_mouse_info.command_buffer, 
					{port = KBM_DATA_PORT, byte = 0xF5, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // disable scanning
					{port = KBM_DATA_PORT, byte = 0xf0, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // SET scan set
					{port = KBM_DATA_PORT, byte = 0x02, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // set 2
					{port = KBM_DATA_PORT, byte = 0xf0, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // GET scan set
					{port = KBM_DATA_PORT, byte = 0x00, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // (get subcommand)
				)
				break
			}
		}
		// hlt needed here otherwise this will hold the lock for such a high percentage of the time, the handler won't get a chance to progress
		hlt()
	}
	keyboard_scan_code_set := 2
	for i in 0..<250 { // up to ~250ms for the keyboard to set the type and ACK. If we don't get a response, default to set 2.
		if guard_mouse_kb_io() {
			if len(kb_mouse_info.incoming_keyboard_buffer) >= 1 {
				res := u8Hex(kb_mouse_info.incoming_keyboard_buffer[0])
				if res >= 1 && res <= 3 {
					keyboard_scan_code_set = int(res)
				} else {
					kprint_exclusive("kb responded with unrecognized mode number ", res, "\n")
				}
				
				kprint_exclusive("kb is in mode ", keyboard_scan_code_set, "\n")
				ordered_remove(&kb_mouse_info.incoming_keyboard_buffer, 0)
				break
			}
		}
		hlt()
	}
	// re-enable scanning
	for {
		if guard_mouse_kb_io() {
			append_fixed_capacity_elems(&kb_mouse_info.command_buffer, 
				{port = KBM_DATA_PORT, byte = 0xF4, flush = FLUSH_TYPE_BLOCK, ack_type_is_mouse = false}, // enable scanning
			)
			break
		}
		hlt()
	}
	kprint_exclusive("made it past kb setup\n")

	interrupt_globals.ap_cores_released = true
	for {
		hlt()
		// input mouse & keyboard handling. Without the lock, we might be racing with the interrupt handler
		if _, swap_success := intrinsics.atomic_compare_exchange_strong(&kb_mouse_info.locked, false, true); swap_success {
			defer intrinsics.atomic_store(&kb_mouse_info.locked, false)
			// just drain the mouse queue. We're not using it yet.
			clear(&kb_mouse_info.incoming_mouse_buffer)
			// print whatever key events
			key_events: [dynamic; KBM_BUFFER_SIZE]KeyInfo = {}
			_ = dangerous_read_next_keys(&key_events)
			for key_event in key_events {
				if key_event.pressed {
					if key_event.code == .KEY_UP && key_event.pressed {
						fill += 0x11
						cls({r = fill})
					} else if key_event.code == .KEY_DOWN {
						fill -= 0x11
						cls({r = fill})
					}
				}
			}
		}
		for &controller in usb_globals.xhci_controllers {
			usb_poll(&controller)
		}
	}
}

estimate_rsp :: #force_no_inline proc() -> rawptr{
	return (asm () -> (v:rawptr) [#volatile, v=%rsp] {})()
}

memfill_u32 :: asm(base: rawptr, fill: u32, count: u64) [base = %rdi, fill = %rax, count = %rcx, #clobber %ecx, #preserve %eax, #clobber %edi, #clobber memory, #clobber %flags] {
	cld
	rep
	stosd
}
memfill_u16 :: asm(base: rawptr, fill: u16, count: u64) [base = %rdi, fill = %rax, count = %rcx, #clobber %ecx, #preserve %eax, #clobber %edi, #clobber memory, #clobber %flags] {
	cld
	rep
	stosw
}
memfill_u8 :: asm(base: rawptr, fill: u8, count: u64) [base = %rdi, fill = %rax, count = %rcx, #clobber %ecx, #preserve %eax, #clobber %edi, #clobber memory, #clobber %flags] {
	cld
	rep
	stosb
}
cls :: proc "contextless"(color: Color) {
	vbe_mode := vbe_mode_info^
	if vbe_mode.bits_per_pixel == 32 {
		color := format_color(color, u32)
		for j in 0..<u32(vbe_mode.y_resolution) {
			pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j))
			memfill_u32(pixel, color, u64(vbe_mode.x_resolution))
		}
	} else if vbe_mode.bits_per_pixel == 24 {
		// it's fucking unaligned damn it. and u24 isn't a thing I can do
		color := format_color(color, u32)
		u24 :: struct { l,m,h: u8 }
		v: u24 = (cast(^u24)&color)^
		for j in 0..<u32(vbe_mode.y_resolution) {
			pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j))
			line := slice.from_ptr(cast(^u24)pixel, int(vbe_mode.x_resolution))
			slice.fill(line, v)
		}

	} else if vbe_mode.bits_per_pixel == 16 {
		color := format_color(color, u16)
		for j in 0..<u32(vbe_mode.y_resolution) {
			pixel := rawptr(uintptr(vbe_mode.phys_base_pointer + u32(vbe_mode.bytes_per_scanline) * j))
			memfill_u16(pixel, color, u64(vbe_mode.x_resolution))
		}
	}
}

Color :: struct {
	b,g,r,a: u8
}
// we could have some weird formats in use
format_color :: proc "contextless" (color: Color, $output_type: typeid) -> output_type {
	red, green, blue: u32
	if vbe_mode_info.direct_color_red_mask_size < 8 {
		red = u32(color.r) >> (8 - vbe_mode_info.direct_color_red_mask_size)
	} else {
		red = u32(color.r) << (vbe_mode_info.direct_color_red_mask_size - 8)
	}
	if vbe_mode_info.direct_color_green_mask_size < 8 {
		green = u32(color.g) >> (8 - vbe_mode_info.direct_color_green_mask_size)
	} else {
		green = u32(color.g) << (vbe_mode_info.direct_color_green_mask_size - 8)
	}
	if vbe_mode_info.direct_color_blue_mask_size < 8 {
		blue = u32(color.b) >> (8 - vbe_mode_info.direct_color_blue_mask_size)
	} else {
		blue = u32(color.b) << (vbe_mode_info.direct_color_blue_mask_size - 8)
	}

	return output_type((red << vbe_mode_info.direct_color_red_field_pos) |
			(green << vbe_mode_info.direct_color_green_field_pos) |
			(blue << vbe_mode_info.direct_color_blue_field_pos))
}
