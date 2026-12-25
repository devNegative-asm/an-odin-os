BITS 16
; temp stack space is up here, before start.

ORG 0x7C00
start:
	xor ax, ax
	mov ds, ax
	mov ss, ax
	mov [boot_drive], dl
	lea sp, [start]

	; load the protected mode code into memory off disk
	sti
	lea si, [dap]
	mov dl, [boot_drive]
	mov ah, 0x42
	int 0x13


	; before going into protected mode, we need to query the memory map. Put it into 0x7E00 in 32 (0x20) byte chunks, repeat up to 1024 times
	; header is a qword indicating the size. 0 if we're done.
	xor ebx, ebx
	mov ax, 0x7e0
	mov es, ax
	xor di,di

load_addr_map_loop:

	mov ecx, 0x18
	mov edx, 0x534D4150
	mov eax, 0xe820
	mov DWORD es:[di+4], 0
	add di, 0x08
	mov DWORD es:[di+20], 1 ; indicate we want the extended thingy
	int 15h
	mov DWORD es:[di-8], 0
	jc end_load_addr_map_loop
	mov DWORD es:[di-8], ecx
	add di, 0x18
	cmp di, 0x8000
	je end_load_addr_map_loop
	test ebx, ebx
	jnz load_addr_map_loop

end_load_addr_map_loop:
	jmp 0x2000:0x0000

times 400-($-$$) db 0
align 4
boot_drive:
	dd 0
dap:
	db 0x10			 ; Packet size
	db 0				; Reserved
	dw 0x40			 ; Number of sectors
	dw 0x0000		   ; Destination offset
	dw 0x2000		   ; Destination segment (0x20000)
	dq 1				; Starting sector


times 446-($-$$) db 0

; kernel boot stuff
db 0x80
db 0
db 0
db 0
db 0xDA ; non-filesystem data
db 0
db 0
db 0
dd 1
dd 65536
; first data partition
db 0x00
db 0
db 0
db 0
db 0x83 ; linux filesystem
db 0
db 0
db 0
dd 65540
dd (1<<23)-65540

times 510-($-$$) db 0
dw 0xAA55
