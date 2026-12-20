BITS 16
BASE equ 0x20000
ORG BASE


; still in real mode
_start:
	; next up we're getting our linear framebuffer info and putting it into lower memory (0x500). We can examine these modes later in long mode if we want to
	; but for the moment, it's best to run some heuristics and pick a "good enough" mode while we're still in real mode and can easily set the mode with BIOS.
	; get VBE controller information
	xor ax, ax
	mov es, ax
	mov di, 0x500
	mov ah, 0x4f
	mov DWORD [di], '2EBV'
	int 10h

	; get the mode list pointer
	mov si, [0x500 + 14]
	mov gs, [0x500 + 16]
	mov ax, 0xfe0
	mov es, ax
	xor di, di

	; best mode and total pixel count
	xor bx, bx
	mov byte cs:[best_planes], 0
	mov byte cs:[best_8bit], 0
	mov byte cs:[best_channels], 0
	mov byte cs:[best_layout], 0
	mov word cs:[best_mode], 0
	mov dword cs:[best_pixels], 0
modes_loop:
	mov cx, gs:[si]
	add cx, 1
	jz modes_loop_end
	dec cx
	mov ax, 0x4f01
	int 10h
	cmp ax, 0x004f
	jne modes_next
	; require supported, graphics, and linear framebuffer
	mov ax, es:[di]
	and ax, 0x0099
	cmp ax, 0x0099
	jne modes_next
	; Color component masks are meaningful for direct-color modes (model 6).
	cmp byte [es:di + 0x1b], 6
	jne modes_next

	call consider_mode

modes_next:
	add si, 2
	jnc modes_no_segment_wrap

	mov ax, gs
	add ax, 0x1000
	mov gs, ax

modes_no_segment_wrap:
	add di, 256
	jnz modes_loop

modes_loop_end:
	; retrieve the selected mode's information block. If it's mode 0, we're fucked, but I honestly don't care.
	; if every mode is some garbage from 1950, I don't even want to support that display.
	; multi-plane or YUV support could be cool, but no. At least not until I get into real mode and can set up real drivers.
	mov cx, cs:[best_mode]
	xor ax, ax
	mov es, ax
	mov di, 0x700
	mov ax, 0x4f01
	int 10h

	; set the selected mode with linear framebuffer enabled
	mov bx, cx
	or bx, 0x4000
	mov ax, 0x4f02
	int 10h
	; life is too short to spend time detecting errors
	jmp enable_protected

; Compare by planes, 8-bit RGB, 32-bit padded RGB, pixel count, then layout.
; pushad keeps every general register used by the enumeration loop intact.
consider_mode:
	pushad
	; Candidate plane count and channel depth.
	xor eax, eax
	cmp byte es:[di + 0x18], 1
	sete al
	mov cs:[candidate_planes], al
	mov byte cs:[candidate_8bit], 1
	cmp byte es:[di + 0x1f], 8
	jne .not_8bit
	cmp byte es:[di + 0x21], 8
	jne .not_8bit
	cmp byte es:[di + 0x23], 8
	jne .not_8bit
	cmp byte es:[di + 0x19], 24
	je .channels_start
	cmp byte es:[di + 0x19], 32
	jne .not_8bit
	jmp .channels_start
	.not_8bit:
	mov byte cs:[candidate_8bit], 0
	; Prefer 32-bit RGB plus padding, then 24-bit RGB.
	.channels_start:
	mov byte cs:[candidate_channels], 0
	cmp byte cs:[candidate_8bit], 1
	jne .channels_done
	cmp byte es:[di + 0x19], 32
	jne .check_rgb
	mov byte cs:[candidate_channels], 2
	jmp .channels_done
	.check_rgb:
	mov byte cs:[candidate_channels], 1
	.channels_done:
	; Prefer BGRX over RGBX; within either layout, prefer X at bit 24.
	xor eax, eax
	cmp byte cs:[candidate_channels], 2
	jne .order_done
	; Rank: BGRX, RGBX, BGR with X elsewhere, RGB with X elsewhere.
	cmp byte es:[di + 0x20], 0
	jne .check_bgr
	cmp byte es:[di + 0x22], 8
	jne .order_done
	cmp byte es:[di + 0x24], 16
	jne .order_done
	; RGB with X elsewhere has score 0.
	cmp byte es:[di + 0x25], 8
	jne .order_done
	cmp byte es:[di + 0x26], 24
	jne .order_done
	mov al, 2
	jmp .order_done
	.check_bgr:
	cmp byte es:[di + 0x20], 16
	jne .order_done
	cmp byte es:[di + 0x22], 8
	jne .order_done
	cmp byte es:[di + 0x24], 0
	jne .order_done
	cmp byte es:[di + 0x25], 8
	jne .order_done
	mov al, 1
	cmp byte es:[di + 0x26], 24
	jne .order_done
	mov al, 3
	.order_done:
	mov cs:[candidate_layout], al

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

enable_protected:

	; enable global descriptor table
	cli
	xor ax, ax
	mov es, ax
	lgdt cs:[gdtr_desc]

	mov eax, cr0 
	or al, 1	   ; set PE (Protection Enable) bit in CR0 (Control Register 0)
	mov cr0, eax

	jmp dword 08h:protected

ALIGN 64
gdtr_desc:
	dw gdt_end - gdt - 1
	dd gdt

ALIGN 64
gdt:
	dq 0

	;code 
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x9a ; access byte
	db 0xcf ; limit + flags
	db 0 ; base
	;code x64
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x9a ; access byte
	db 0xaf ; limit + flags
	db 0 ; base
	;data
	dw 0xffff ; limit
	dw 0 ; base
	db 0
	db 0x92 ; access byte
	db 0xcf ; limit + flags
	db 0 ; base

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

	mov edx, cr4
	; enable rdtsc at all privelege levels and turn off PCID
	and edx, ~((1 << 2) | (1 << 17))
	; enable PAE, SSE, and global tables 
	or edx, (1 << 10) | (1 << 9) | (1 << 7) | (1 << 5)
	mov cr4, edx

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
	or ecx, (1 << 31) | (1 << 0)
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

	; Find the AHCI BAR and identity-map its MMIO range uncached.
	call find_ahci_mmio
	jc ahci_mmio_fail
	mov r12, rax				 ; Physical MMIO base
	mov r13, rdx				 ; MMIO range size
	mov r14, rax
	and r14, -0x200000			; First 2 MiB page covering the range
	lea r15, [r12 + r13]		 ; End of MMIO range
	mov rax, 0x100000000
	cmp r15, rax
	ja ahci_mmio_fail

map_ahci_mmio_page:
	cmp r14, r15
	jae map_ahci_mmio_done

	; Select the page directory from the address's 1 GiB region.
	mov rcx, r14
	shr rcx, 30
	lea rdi, [rel page_map_lv_3]
	mov rdi, [rdi + rcx*8]
	and rdi, -4096

	; Install an uncached 2 MiB identity mapping (P|RW|PWT|PCD|PS).
	mov rax, r14
	shr rax, 21
	and eax, 0x1FF
	mov rdx, r14
	or rdx, 0x09B
	mov [rdi + rax*8], rdx
	invlpg [r14]

	add r14, 0x200000
	jmp map_ahci_mmio_page

map_ahci_mmio_done:

	; load the rest of the sectors (65 + ) via sata
	jmp load_sectors_boot

ahci_mmio_fail:
	cli
ahci_mmio_halt:
	hlt
	jmp ahci_mmio_halt

%include "sataloader.asm"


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
	; enable PAE, SSE, and global tables 
	or edx, (1 << 10) | (1 << 9) | (1 << 7) | (1 << 5)
	mov cr4, edx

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
	or ecx, (1 << 31) | (1 << 0)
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


times 0x8000-($-$$) db 0
; 28000