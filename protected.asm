BITS 16
BASE equ 0x20000
ORG BASE

EDID_SEG equ 0x1fe0
MODEINFO_SEG equ 0x0fe0
DAP_ADDR equ (404 + 0x7c00)
BOOT_DRIVE_ADDR equ (400 + 0x7c00)

; still in real mode
_start:
	; Establish the real-mode data segments before using absolute low-memory addresses.
	xor ax, ax
	mov ds, ax
	mov es, ax
	mov byte cs:[edid_valid], 0

	; Request a VBE 2.0+ controller information block.
	mov di, 0x500
	mov dword [di], 'VBE2'
	mov ax, 0x4f00
	int 10h
	cmp ax, 0x004f
	jne vbe_failed
	xor ax, ax
	mov ds, ax
	mov es, ax
	cmp dword [0x500], 'VESA'
	jne vbe_failed
	cmp word [0x504], 0x0200
	jb vbe_failed
	; Reject a null mode-list pointer before trying to enumerate it.
	mov ax, [0x500 + 14]
	mov dx, [0x500 + 16]
	or ax, dx
	jz vbe_failed

	; Read the monitor's base EDID block through VBE/DDC.
	; The capabilities query requires a null ES:DI pointer.
	xor ax, ax
	mov es, ax
	xor di, di
	mov ax, 0x4f15
	xor bx, bx
	xor cx, cx
	xor dx, dx
	int 10h
	cmp ax, 0x004f
	jne .edid_invalid

	; Read EDID block zero into 1FE0:0000 (physical 0x1FE00).
	mov ax, EDID_SEG
	mov es, ax
	xor di, di
	mov ax, 0x4f15
	mov bx, 0x0001
	xor cx, cx
	xor dx, dx
	int 10h
	cmp ax, 0x004f
	jne .edid_invalid
	mov ax, EDID_SEG
	mov es, ax

	; Check the EDID header, version, and 128-byte checksum.
	xor si, si
	cmp byte es:[si], 0
	jne .edid_invalid
	inc si
	mov cx, 6
.edid_ff:
	cmp byte es:[si], 0xff
	jne .edid_invalid
	inc si
	loop .edid_ff
	cmp byte es:[si], 0
	jne .edid_invalid
	cmp byte es:[0x12], 1
	jne .edid_invalid
	xor ax, ax
	xor si, si
	mov cx, 128
.edid_sum:
	add al, es:[si]
	inc si
	loop .edid_sum
	test al, al
	jnz .edid_invalid
	mov byte cs:[edid_valid], 1
	jmp .edid_done
.edid_invalid:
	mov byte cs:[edid_valid], 0
.edid_done:
	; BIOS calls are not relied upon to preserve DS.
	xor ax, ax
	mov ds, ax

	; Get the VBE mode-list pointer.
	mov si, [0x500 + 14]
	mov gs, [0x500 + 16]
	; ModeInfoBlock slots occupy 0xFE00..0x1FDFF. The EDID buffer
	; immediately follows that region at physical address 0x1FE00.
	mov ax, MODEINFO_SEG
	mov es, ax
	xor di, di

	; Best mode and total pixel count.
	xor bx, bx
	mov byte cs:[best_planes], 0
	mov byte cs:[best_8bit], 0
	mov byte cs:[best_channels], 0
	mov byte cs:[best_layout], 0
	mov word cs:[best_mode], 0
	mov dword cs:[best_pixels], 0
modes_loop:
	mov cx, gs:[si]
	cmp cx, 0xffff
	je modes_loop_end
	call vbe_get_mode_info
	cmp ax, 0x004f
	jne modes_next
	; Require supported, graphics, and linear framebuffer.
	mov ax, es:[di]
	and ax, 0x0099
	cmp ax, 0x0099
	jne modes_next
	; Color component masks are meaningful for direct-color modes (model 6).
	cmp byte es:[di + 0x1b], 6
	jne modes_next
	call monitor_supports_mode
	jnc modes_next

	call consider_mode

modes_next:
	add si, 2
	jnc modes_no_segment_wrap
	mov ax, gs
	add ax, 0x1000
	mov gs, ax
modes_no_segment_wrap:
	; Each ModeInfoBlock is 256 bytes; the buffer holds at most 256 entries.
	add di, 256
	jnz modes_loop

modes_loop_end:
	cmp word cs:[best_mode], 0
	jne .mode_selected
	call find_vga_fallback
	cmp word cs:[best_mode], 0
	je .mode_set_failed
.mode_selected:
	; Retrieve the selected mode's information block at 0000:0700.
	mov cx, cs:[best_mode]
	xor ax, ax
	mov es, ax
	mov di, 0x700
	call vbe_get_mode_info
	cmp ax, 0x004f
	jne .mode_set_failed

	; Set the selected mode with linear framebuffer enabled.
	mov bx, cs:[best_mode]
	and bx, 0x7fff
	or bx, 0x4000
	mov ax, 0x4f02
	int 10h
	cmp ax, 0x004f
	jne .mode_set_failed
	jmp enable_protected

.mode_set_failed:
	jmp modeset_halt
vbe_failed:
	jmp modeset_halt

; VBE 4F01 wrapper. Preserve the enumeration state and return AX from the BIOS.
vbe_get_mode_info:
	pushad
	push ds
	push es
	push fs
	push gs
	mov ax, 0x4f01
	int 10h
	mov word cs:[vbe_status], ax
	pop gs
	pop fs
	pop es
	pop ds
	popad
	mov ax, cs:[vbe_status]
	ret

; Compare by planes, valid 8-bit RGB components, padded 32-bit RGB,
; pixel count, then channel byte layout.
consider_mode:
	pushad
	; Candidate plane count.
	xor eax, eax
	cmp byte es:[di + 0x18], 1
	sete al
	mov cs:[candidate_planes], al
	mov byte cs:[candidate_8bit], 0
	mov byte cs:[candidate_channels], 0
	mov byte cs:[candidate_layout], 0

	; RGB components must each be 8 bits and occupy distinct byte positions.
	cmp byte es:[di + 0x1f], 8
	jne .color_done
	cmp byte es:[di + 0x21], 8
	jne .color_done
	cmp byte es:[di + 0x23], 8
	jne .color_done

	cmp byte es:[di + 0x19], 24
	je .rgb24
	cmp byte es:[di + 0x19], 32
	jne .color_done

	; A 32-bit mode can use any permutation of the four byte positions.
	; The reserved byte, when described, must occupy the remaining position.
	mov al, es:[di + 0x20]
	cmp al, 0
	je .red32_position_ok
	cmp al, 8
	je .red32_position_ok
	cmp al, 16
	je .red32_position_ok
	cmp al, 24
	jne .color_done
.red32_position_ok:
	mov al, es:[di + 0x22]
	cmp al, 0
	je .green32_position_ok
	cmp al, 8
	je .green32_position_ok
	cmp al, 16
	je .green32_position_ok
	cmp al, 24
	jne .color_done
.green32_position_ok:
	mov al, es:[di + 0x24]
	cmp al, 0
	je .blue32_position_ok
	cmp al, 8
	je .blue32_position_ok
	cmp al, 16
	je .blue32_position_ok
	cmp al, 24
	jne .color_done
.blue32_position_ok:
	mov al, es:[di + 0x20]
	cmp al, es:[di + 0x22]
	je .color_done
	cmp al, es:[di + 0x24]
	je .color_done
	mov al, es:[di + 0x22]
	cmp al, es:[di + 0x24]
	je .color_done

	cmp byte es:[di + 0x25], 0
	je .rgb32_without_padding
	cmp byte es:[di + 0x25], 8
	jne .color_done
	mov al, es:[di + 0x26]
	cmp al, 0
	je .reserved32_position_ok
	cmp al, 8
	je .reserved32_position_ok
	cmp al, 16
	je .reserved32_position_ok
	cmp al, 24
	jne .color_done
.reserved32_position_ok:
	cmp al, es:[di + 0x20]
	je .color_done
	cmp al, es:[di + 0x22]
	je .color_done
	cmp al, es:[di + 0x24]
	je .color_done
	mov byte cs:[candidate_8bit], 1
	mov byte cs:[candidate_channels], 2
	; Default rank for other valid permutations; prefer BGRX, then RGBX.
	mov byte cs:[candidate_layout], 1
	cmp byte es:[di + 0x20], 16
	jne .check_rgbx
	cmp byte es:[di + 0x22], 8
	jne .check_rgbx
	cmp byte es:[di + 0x24], 0
	jne .check_rgbx
	cmp byte es:[di + 0x26], 24
	jne .check_rgbx
	mov byte cs:[candidate_layout], 3
	jmp .color_done
.check_rgbx:
	cmp byte es:[di + 0x20], 0
	jne .color_done
	cmp byte es:[di + 0x22], 8
	jne .color_done
	cmp byte es:[di + 0x24], 16
	jne .color_done
	cmp byte es:[di + 0x26], 24
	jne .color_done
	mov byte cs:[candidate_layout], 2
	jmp .color_done
.rgb32_without_padding:
	mov byte cs:[candidate_8bit], 1
	jmp .color_done
.rgb24:
	; A packed 24-bit mode has only byte positions 0, 8, and 16.
	mov al, es:[di + 0x20]
	cmp al, 0
	je .red24_position_ok
	cmp al, 8
	je .red24_position_ok
	cmp al, 16
	jne .color_done
.red24_position_ok:
	mov al, es:[di + 0x22]
	cmp al, 0
	je .green24_position_ok
	cmp al, 8
	je .green24_position_ok
	cmp al, 16
	jne .color_done
.green24_position_ok:
	mov al, es:[di + 0x24]
	cmp al, 0
	je .blue24_position_ok
	cmp al, 8
	je .blue24_position_ok
	cmp al, 16
	jne .color_done
.blue24_position_ok:
	mov al, es:[di + 0x20]
	cmp al, es:[di + 0x22]
	je .color_done
	cmp al, es:[di + 0x24]
	je .color_done
	mov al, es:[di + 0x22]
	cmp al, es:[di + 0x24]
	je .color_done
	cmp byte es:[di + 0x25], 0
	jne .color_done
	mov byte cs:[candidate_8bit], 1
	mov byte cs:[candidate_channels], 1
.color_done:
	; Compare tuple fields in priority order.
	mov al, cs:[candidate_planes]
	cmp al, cs:[best_planes]
	ja .select
	jb .done
	mov al, cs:[candidate_8bit]
	cmp al, cs:[best_8bit]
	ja .select
	jb .done
	mov al, cs:[candidate_channels]
	cmp al, cs:[best_channels]
	ja .select
	jb .done
	; Total pixel count, width * height.
	movzx eax, word es:[di + 0x12]
	movzx edx, word es:[di + 0x14]
	mul edx
	cmp eax, cs:[best_pixels]
	ja .select
	jb .done
	mov al, cs:[candidate_layout]
	cmp al, cs:[best_layout]
	jbe .done
.select:
	mov al, cs:[candidate_planes]
	mov cs:[best_planes], al
	mov al, cs:[candidate_8bit]
	mov cs:[best_8bit], al
	mov al, cs:[candidate_channels]
	mov cs:[best_channels], al
	mov al, cs:[candidate_layout]
	mov cs:[best_layout], al
	movzx eax, word es:[di + 0x12]
	movzx edx, word es:[di + 0x14]
	mul edx
	mov cs:[best_pixels], eax
	mov cs:[best_mode], cx
.done:
	popad
	ret

best_planes: db 0
best_8bit: db 0
best_channels: db 0
best_layout: db 0
best_mode: dw 0
best_pixels: dd 0
candidate_planes: db 0
candidate_8bit: db 0
candidate_channels: db 0
candidate_layout: db 0
edid_valid: db 0
vbe_status: dw 0
fallback_count: dw 0

; CF is set when the current VBE mode resolution is listed in the base EDID block.
; This deliberately matches resolution only; VBE ModeInfoBlock does not identify
; the selected refresh rate or whether the monitor's matching DTD is interlaced.
monitor_supports_mode:
	push ax
	push bx
	push cx
	push dx
	push si
	push di
	push bp
	push fs
	cmp byte cs:[edid_valid], 1
	jne .no
	mov ax, EDID_SEG
	mov fs, ax
	mov bp, es:[di + 0x12]
	mov bx, es:[di + 0x14]
	; Established timings (resolution match; refresh is not represented by VBE).
	mov si, established_modes
	mov cx, 17
.established_loop:
	mov ax, cs:[si]
	cmp ax, bp
	jne .established_next
	mov ax, cs:[si+2]
	cmp ax, bx
	jne .established_next
	movzx di, byte cs:[si+4]
	mov al, cs:[si+5]
	test byte fs:[di], al
	jnz .yes
.established_next:
	add si, 6
	loop .established_loop
	; Eight standard timings.
	mov si, 0x26
	mov cx, 8
.standard_loop:
	mov al, fs:[si]
	mov ah, fs:[si+1]
	cmp al, 0
	je .standard_next
	cmp ax, 0x0101
	je .standard_next
	movzx dx, al
	add dx, 31
	shl dx, 3
	cmp dx, bp
	jne .standard_next
	mov dx, bp
	shr ah, 6
	cmp ah, 0
	jne .ratio_43
	; EDID revisions before 1.3 define aspect code 00 as square pixels.
	cmp byte fs:[0x13], 3
	jae .ratio_16_10
	jmp .height_ready
.ratio_16_10:
	imul dx, 10
	shr dx, 4
	jmp .height_ready
.ratio_43:
	cmp ah, 1
	jne .ratio_54
	imul dx, 3
	shr dx, 2
	jmp .height_ready
.ratio_54:
	cmp ah, 2
	jne .ratio_169
	; 5:4 means height = width * 4 / 5.
	push cx
	mov ax, bp
	shl ax, 2
	xor dx, dx
	mov cx, 5
	div cx
	mov dx, ax
	pop cx
	jmp .height_ready
.ratio_169:
	imul dx, 9
	shr dx, 4
.height_ready:
	cmp dx, bx
	je .yes
.standard_next:
	add si, 2
	loop .standard_loop
	; Four detailed timing descriptors in the base EDID block.
	mov si, 0x36
	mov cx, 4
.detailed_loop:
	cmp word fs:[si], 0
	je .detailed_next
	movzx eax, byte fs:[si+2]
	movzx edx, byte fs:[si+4]
	and edx, 0xf0
	shl edx, 4
	or eax, edx
	cmp ax, bp
	jne .detailed_next
	movzx eax, byte fs:[si+5]
	movzx edx, byte fs:[si+7]
	and edx, 0xf0
	shl edx, 4
	or eax, edx
	cmp ax, bx
	je .yes
.detailed_next:
	add si, 18
	loop .detailed_loop
.no:
	clc
	jmp .done
.yes:
	stc
.done:
	pop fs
	pop bp
	pop di
	pop si
	pop dx
	pop cx
	pop bx
	pop ax
	ret

; Width, height, EDID byte offset, flag mask.
established_modes:
	dw 720, 400
	db 0x23, 0x80
	dw 720, 400
	db 0x23, 0x40
	dw 640, 480
	db 0x23, 0x20
	dw 640, 480
	db 0x23, 0x10
	dw 640, 480
	db 0x23, 0x08
	dw 640, 480
	db 0x23, 0x04
	dw 800, 600
	db 0x23, 0x02
	dw 800, 600
	db 0x23, 0x01
	dw 800, 600
	db 0x24, 0x80
	dw 800, 600
	db 0x24, 0x40
	dw 832, 624
	db 0x24, 0x20
	dw 1024, 768
	db 0x24, 0x10
	dw 1024, 768
	db 0x24, 0x08
	dw 1024, 768
	db 0x24, 0x04
	dw 1024, 768
	db 0x24, 0x02
	dw 1280, 1024
	db 0x24, 0x01
	dw 1152, 870
	db 0x25, 0x80

; Select the deepest 640x480 direct-color graphics/LFB mode with one plane.
find_vga_fallback:
	pushad
	mov si, [0x500 + 14]
	mov gs, [0x500 + 16]
	xor bp, bp
	mov word cs:[fallback_count], 0
	mov ax, MODEINFO_SEG
	mov es, ax
	xor di, di
.loop:
	cmp word cs:[fallback_count], 256
	jae .done
	inc word cs:[fallback_count]
	mov cx, gs:[si]
	cmp cx, 0xffff
	je .done
	call vbe_get_mode_info
	cmp ax, 0x004f
	jne .next
	mov ax, es:[di]
	and ax, 0x0099
	cmp ax, 0x0099
	jne .next
	cmp byte es:[di+0x18], 1
	jne .next
	cmp byte es:[di+0x1b], 6
	jne .next
	cmp word es:[di+0x12], 640
	jne .next
	cmp word es:[di+0x14], 480
	jne .next
	cmp byte es:[di+0x19], 16
	jb .next
	movzx ax, byte es:[di+0x19]
	cmp ax, bp
	jbe .next
	mov bp, ax
	mov cs:[best_mode], cx
.next:
	add si, 2
	jnc .loop
	mov ax, gs
	add ax, 0x1000
	mov gs, ax
	jmp .loop
.done:
	popad
	ret

modeset_halt:
	cli
.halt:
	hlt
	jmp .halt

enable_protected:


	; enable global descriptor table
	cli
	xor ax, ax
	mov es, ax
	lgdt cs:[gdtr_desc]

	mov eax, cr0 
	or al, 1	   ; set PE (Protection Enable) bit in CR0 (Control Register 0)
	mov cr0, eax

	jmp dword 0x08:protected

ALIGN 64
gdtr_desc:
	dw gdt_end - gdt - 1
	dd gdt

ALIGN 64
gdt:
	dq 0

	; code 
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x9a ; access byte
	db 0xcf ; limit + flags
	db 0 ; base
	; code x64
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x9a ; access byte
	db 0xaf ; limit + flags
	db 0 ; base
	; data
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x92 ; access byte
	db 0xcf ; limit + flags
	db 0 ; base
	; data 16 bit
	dw 0xffff
	dw 0x0000
	db 0x02
	db 0x92
	db 0x00
	db 0
	; code 16 bit
	dw 0xffff
	dw 0x0000
	db 0x02
	db 0x9a
	db 0x00
	db 0

gdt_end:

BITS 32
protected:

	
	; update segments to use the new data segment. skip cs since that is set by the far jump
	mov ax, 18h
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax

protected__start:
	cli
protected_start:

	mov esp, 0x10000000

	; The OS belongs at address 0x100000
	; but real mode can't write there, so we memcpy instead

	push (SECTOR_COUNT + 7)/8
	push 0x100000
	push 65
load_os_loop:
	mov DWORD [realmode_thunk_esi], DAP_ADDR
	mov al, [BOOT_DRIVE_ADDR]
	mov [realmode_thunk_edx], eax
	mov DWORD [realmode_thunk_eax], 0x4200
	mov DWORD [realmode_thunk_interrupt_number], 0x13
	mov WORD [DAP_ADDR + 2], 8
	mov WORD [DAP_ADDR + 4], 0x0000 ; Destination offset
	mov WORD [DAP_ADDR + 6], 0x2800 ; Destination segmen
	pop eax
	mov DWORD [DAP_ADDR + 8], eax ; Starting sector
	mov DWORD [DAP_ADDR + 12], 0 ; starting sector high
	add eax, 8
	push eax
	call run_bios_thunk_32
	pop ebp
	pop edi
	mov esi, 0x28000
	mov ecx, 4096
	cld
	rep movsb
	pop eax; sector count
	sub eax, 1
	push eax
	push edi
	push ebp
	jnz load_os_loop
	add esp, 12

	mov edx, cr4
	; enable rdtsc at all privelege levels and turn off PCID
	and edx, ~((1 << 2) | (1 << 17))
	; enable PAE, SSE, global tables, and OSXSAVE for AVX state management
	or edx, (1 << 18) | (1 << 10) | (1 << 9) | (1 << 7) | (1 << 5)
	mov cr4, edx
	mov ecx, 0
	mov eax, 7 ; enable x87, SSE, and AVX state in XCR0
	mov edx, 0
	xsetbv

	; set long mode enable (bit 8 of MSR 0xC0000080) and allow setting execute-disable (bit 11 of MSR 0xC0000080), and syscall_enable (bit 0)
	mov ecx, 0xC0000080
	rdmsr
	or  eax, (1 << 8) | (1 << 11) | 1
	wrmsr

	; pick level 4 page table
	lea eax, page_map_lv_4
	mov cr3, eax

	mov ecx, cr0
	; enable paging, MP/NE, and clear EM for AVX/SSE state
	and ecx, ~(1 << 2)
	or ecx, (1 << 31) | (1 << 5) | (1 << 1) | (1 << 0)
	mov cr0, ecx

	mov ax, 0x18
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	jmp 0x10:reloadCS

BITS 64
default rel
reloadCS:

	xor rax, rax
	mov rax, 0xB8004
	mov word [rax], 0x0F59

	; we are in 64 bit mode. Cool.
	mov esp, 0x10000000 - 0x200000
	call       0x100000



; starting page map - let's identity map 256MiB at the start of RAM

align 4096
page_map_lv_4:
	dq (page_map_lv_3 - $$ + BASE) | 0x003
	times 4096 - ($ - page_map_lv_4) db 0

align 4096
page_map_lv_3:
	dq (page_map_lv_2 - $$ + BASE) | 0x003
	dq (page_map_lv_2_1 - $$ + BASE) | 0x003
	dq (page_map_lv_2_2 - $$ + BASE) | 0x003
	dq (page_map_lv_2_3 - $$ + BASE) | 0x003
	times 4096 - ($ - page_map_lv_3) db 0

align 4096
page_map_lv_2:
	; set ps = 1 so the entry is 2MiB instead of using leaf 4k pages
	dq (0x0 << 21) | 0x183
	dq (0x1 << 21) | 0x183
	dq (0x2 << 21) | 0x183
	dq (0x3 << 21) | 0x183
	dq (0x4 << 21) | 0x183
	dq (0x5 << 21) | 0x183
	dq (0x6 << 21) | 0x183
	dq (0x7 << 21) | 0x183
	dq (0x8 << 21) | 0x183
	dq (0x9 << 21) | 0x183
	dq (0xA << 21) | 0x183
	dq (0xB << 21) | 0x183
	dq (0xC << 21) | 0x183
	dq (0xD << 21) | 0x183
	dq (0xE << 21) | 0x183
	dq (0xF << 21) | 0x183

	dq (0x10 << 21) | 0x183
	dq (0x11 << 21) | 0x183
	dq (0x12 << 21) | 0x183
	dq (0x13 << 21) | 0x183
	dq (0x14 << 21) | 0x183
	dq (0x15 << 21) | 0x183
	dq (0x16 << 21) | 0x183
	dq (0x17 << 21) | 0x183
	dq (0x18 << 21) | 0x183
	dq (0x19 << 21) | 0x183
	dq (0x1A << 21) | 0x183
	dq (0x1B << 21) | 0x183
	dq (0x1C << 21) | 0x183
	dq (0x1D << 21) | 0x183
	dq (0x1E << 21) | 0x183
	dq (0x1F << 21) | 0x183

	dq (0x20 << 21) | 0x183
	dq (0x21 << 21) | 0x183
	dq (0x22 << 21) | 0x183
	dq (0x23 << 21) | 0x183
	dq (0x24 << 21) | 0x183
	dq (0x25 << 21) | 0x183
	dq (0x26 << 21) | 0x183
	dq (0x27 << 21) | 0x183
	dq (0x28 << 21) | 0x183
	dq (0x29 << 21) | 0x183
	dq (0x2A << 21) | 0x183
	dq (0x2B << 21) | 0x183
	dq (0x2C << 21) | 0x183
	dq (0x2D << 21) | 0x183
	dq (0x2E << 21) | 0x183
	dq (0x2F << 21) | 0x183

	dq (0x30 << 21) | 0x183
	dq (0x31 << 21) | 0x183
	dq (0x32 << 21) | 0x183
	dq (0x33 << 21) | 0x183
	dq (0x34 << 21) | 0x183
	dq (0x35 << 21) | 0x183
	dq (0x36 << 21) | 0x183
	dq (0x37 << 21) | 0x183
	dq (0x38 << 21) | 0x183
	dq (0x39 << 21) | 0x183
	dq (0x3A << 21) | 0x183
	dq (0x3B << 21) | 0x183
	dq (0x3C << 21) | 0x183
	dq (0x3D << 21) | 0x183
	dq (0x3E << 21) | 0x183
	dq (0x3F << 21) | 0x183

	dq (0x40 << 21) | 0x183
	dq (0x41 << 21) | 0x183
	dq (0x42 << 21) | 0x183
	dq (0x43 << 21) | 0x183
	dq (0x44 << 21) | 0x183
	dq (0x45 << 21) | 0x183
	dq (0x46 << 21) | 0x183
	dq (0x47 << 21) | 0x183
	dq (0x48 << 21) | 0x183
	dq (0x49 << 21) | 0x183
	dq (0x4A << 21) | 0x183
	dq (0x4B << 21) | 0x183
	dq (0x4C << 21) | 0x183
	dq (0x4D << 21) | 0x183
	dq (0x4E << 21) | 0x183
	dq (0x4F << 21) | 0x183

	dq (0x50 << 21) | 0x183
	dq (0x51 << 21) | 0x183
	dq (0x52 << 21) | 0x183
	dq (0x53 << 21) | 0x183
	dq (0x54 << 21) | 0x183
	dq (0x55 << 21) | 0x183
	dq (0x56 << 21) | 0x183
	dq (0x57 << 21) | 0x183
	dq (0x58 << 21) | 0x183
	dq (0x59 << 21) | 0x183
	dq (0x5A << 21) | 0x183
	dq (0x5B << 21) | 0x183
	dq (0x5C << 21) | 0x183
	dq (0x5D << 21) | 0x183
	dq (0x5E << 21) | 0x183
	dq (0x5F << 21) | 0x183

	dq (0x60 << 21) | 0x183
	dq (0x61 << 21) | 0x183
	dq (0x62 << 21) | 0x183
	dq (0x63 << 21) | 0x183
	dq (0x64 << 21) | 0x183
	dq (0x65 << 21) | 0x183
	dq (0x66 << 21) | 0x183
	dq (0x67 << 21) | 0x183
	dq (0x68 << 21) | 0x183
	dq (0x69 << 21) | 0x183
	dq (0x6A << 21) | 0x183
	dq (0x6B << 21) | 0x183
	dq (0x6C << 21) | 0x183
	dq (0x6D << 21) | 0x183
	dq (0x6E << 21) | 0x183
	dq (0x6F << 21) | 0x183

	dq (0x70 << 21) | 0x183
	dq (0x71 << 21) | 0x183
	dq (0x72 << 21) | 0x183
	dq (0x73 << 21) | 0x183
	dq (0x74 << 21) | 0x183
	dq (0x75 << 21) | 0x183
	dq (0x76 << 21) | 0x183
	dq (0x77 << 21) | 0x183
	dq (0x78 << 21) | 0x183
	dq (0x79 << 21) | 0x183
	dq (0x7A << 21) | 0x183
	dq (0x7B << 21) | 0x183
	dq (0x7C << 21) | 0x183
	dq (0x7D << 21) | 0x183
	dq (0x7E << 21) | 0x183
	; disable cache by setting bit 4. We will use this page for kernel-owned MMIO ranges.
	dq (0x7F << 21) | 0x193
	; 128 / 512 entries



	times 4096 - ($ - page_map_lv_2) db 0

align 4096
page_map_lv_2_1:
	times 4096 db 0

align 4096
page_map_lv_2_2:
	times 4096 db 0

align 4096
page_map_lv_2_3:
	times 4096 db 0

BITS 16
align 4096
; bootstrap for cpus started via APIC
secondary_cpu_bootstrap_start:
	; the main program is going to dump some data here to make things easier for me, but I have to jump over it first.
	jmp secondary_cpu_bootstrap_post_data
	nop
	nop
	nop
	nop
	nop
	nop
	; assert the address is 8 bytes
times 0x7008 - ($ - $$) db 0

starting_esp:
	dq 0
entry_point_64_addr:
	dq 0
apics_list_ptr:
	dq 0
sanity:
	dq 0
secondary_cpu_bootstrap_post_data:
	mov ax, 0x2000
	mov ds, ax

	; we just want to switch to long mode asap, then jump somewhere.
	; we shouldn't write memory more than once since there's a race condition with other processors starting at the same time.

	; enable global descriptor table
	cli
	xor ax, ax
	mov es, ax
	lgdt [gdtr_desc]

	mov eax, cr0 
	or al, 1	   ; set PE (Protection Enable) bit in CR0 (Control Register 0)
	mov cr0, eax

	jmp dword 08h:protected_ap

BITS 32
protected_ap:
	; update segments to use the new data segment. skip cs since that is set by the far jump
	mov ax, 18h
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax
	cli

	mov edx, cr4
	; enable rdtsc at all privelege levels and turn off PCID
	and edx, ~((1 << 2) | (1 << 17))
	; enable PAE, SSE, global tables, and OSXSAVE for AVX state management
	or edx, (1 << 18) | (1 << 10) | (1 << 9) | (1 << 7) | (1 << 5)
	mov cr4, edx
	mov ecx, 0
	mov eax, 7 ; enable x87, SSE, and AVX state in XCR0
	mov edx, 0
	xsetbv

	; set long mode enable (bit 8 of MSR 0xC0000080) and allow setting execute-disable (bit 11 of MSR 0xC0000080), and syscall_enable (bit 0)
	mov ecx, 0xC0000080
	rdmsr
	or  eax, (1 << 8) | (1 << 11) | 1
	wrmsr

	; pick level 4 page table
	lea eax, page_map_lv_4
	mov cr3, eax

	; enable paging
	mov ecx, cr0
	; enable paging, MP/NE, and clear EM for AVX/SSE state
	and ecx, ~(1 << 2)
	or ecx, (1 << 31) | (1 << 5) | (1 << 1) | (1 << 0)
	mov cr0, ecx

	mov ax, 0x18
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	jmp 0x10:reloadCS_ap

BITS 64
reloadCS_ap:
	; finally, welcome to the (not) real world
	; enable the x2APIC
	mov ecx, 0x1B ; APIC_BASE_MSR
	rdmsr
	or eax, (3 << 10) ; set extd_x2apic and xapic_enable
	wrmsr

	mov ecx, 0x802 ; APIC_LOCAL_ID_REGISTER
	rdmsr
	; eax = local apic id
	mov rsi, [apics_list_ptr]

	; rsi points to a dynamic list of
	; CPU_APIC_PAIR :: struct {
	;     cpu: u32,
	;     apic: u32,
	;     stack: rawptr
	; }
	; the dynamic list itself is
	; struct {
	; 	data: [Capacity]CPU_APIC_PAIR,
	; 	len:  int,
	; }
	; so that is a pointer to 256 * CPU_APIC_PAIR = 256 * 16 bytes, then an 8 byte length.

	mov rcx, [rsi + 256 * 16]
	; find my local apic id in that list. If I don't find it, I'm kinda fucked
	xor edi, edi

find_my_apic_loop:
	cmp ecx, edi
	je this_cpu_does_not_exist
	lea rdx, [rdi * 8]
	mov ebx, [rsi + rdx * 2 + 4]
	cmp ebx, eax
	je found_my_apic
	inc edi
	jmp find_my_apic_loop


this_cpu_does_not_exist:
	cli
	hlt
	jmp this_cpu_does_not_exist

found_my_apic:
	mov rsp, [rsi + rdx*2 + 8]
	mov QWORD [sanity], 123456789
	jmp QWORD [entry_point_64_addr]



BITS 16
finally_in_real_mode:
	xor ax, ax
	mov ss, ax
	mov ax, 0x2000
	mov ds, ax
	mov es, ax
	mov sp, 0x7C00
	mov ebx, cs:[realmode_thunk_ebx]
	mov ecx, cs:[realmode_thunk_ecx]
	mov edx, cs:[realmode_thunk_edx]
	mov edx, cs:[realmode_thunk_edx]
	mov edi, cs:[realmode_thunk_edi]
	mov esi, cs:[realmode_thunk_esi]
	mov ebp, cs:[realmode_thunk_ebp]
	mov ax, cs:[realmode_thunk_es]
	mov es, ax
	mov ax, cs:[realmode_thunk_ds]
	mov ds, ax
	mov ax, cs:[realmode_thunk_gs]
	mov gs, ax
	mov ax, cs:[realmode_thunk_fs]
	mov fs, ax
	mov al, cs:[realmode_thunk_interrupt_number]
	mov byte cs:[interrupt_thunk + 1], al
	mov eax, cs:[realmode_thunk_eax]
	push DWORD cs:[realmode_thunk_eflags]
	popfd
	sti
interrupt_thunk:
	int 0h
	mov cs:[realmode_thunk_eax], eax
	mov cs:[realmode_thunk_ebx], ebx
	mov cs:[realmode_thunk_ecx], ecx
	mov cs:[realmode_thunk_edx], edx
	mov cs:[realmode_thunk_edx], edx
	mov cs:[realmode_thunk_edi], edi
	mov cs:[realmode_thunk_esi], esi
	mov cs:[realmode_thunk_ebp], ebp
	pushfd
	pop eax
	mov cs:[realmode_thunk_eflags], eax
	cli
	mov ax, es
	mov cs:[realmode_thunk_es], ax
	mov ax, ds
	mov cs:[realmode_thunk_ds], ax
	mov ax, gs
	mov cs:[realmode_thunk_gs], ax
	mov ax, fs
	mov cs:[realmode_thunk_fs], ax

	mov ecx, cr0
	or ecx,1
	mov cr0, ecx
	jmp dword 0x08:exit_bios_thunk

BITS 32
exit_bios_thunk:
	mov ax, 18h
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax
	mov esp, [realmode_thunk_esp]
	add esp, 4
	jmp [realmode_thunk_return_addr]
run_bios_thunk_32:
	cli
	mov [realmode_thunk_esp], esp
	pop esp
	mov [realmode_thunk_return_addr], esp
	jmp WORD 0x28:enter_into_real_mode
BITS 16
enter_into_real_mode:
	mov ax, 0x20
	mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax
	mov eax, cr0 
	and al, ~1
	mov cr0, eax
	jmp WORD 0x2000:finally_in_real_mode

times 0x7f80-($-$$) db 0

realmode_thunk_return_addr:
	dd 0
realmode_thunk_eax:
	dd 0
realmode_thunk_eflags:
	dd 0
realmode_thunk_ebx:
	dd 0
realmode_thunk_ecx:
	dd 0
realmode_thunk_edx:
	dd 0
realmode_thunk_edi:
	dd 0
realmode_thunk_esi:
	dd 0
realmode_thunk_ebp:
	dd 0
realmode_thunk_es:
	dd 0
realmode_thunk_ds:
	dd 0
realmode_thunk_gs:
	dd 0
realmode_thunk_fs:
	dd 0
realmode_thunk_esp:
	dd 0
realmode_thunk_interrupt_number:
	db 0

times 0x8000-($-$$) db 0
; 28000
