BITS 16
; temp stack space is up here, before start.

ORG 0x7C00
start:
    cli
    
    mov ax, 0h
    mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax
    mov [boot_drive], dl
    lea sp, [start]

    sti
    lea si, [dap]
    mov dl, [boot_drive]
    mov ah, 0x42
    int 0x13

    cli
    lgdt [gdtr_desc]

    mov eax, cr0 
    or al, 1       ; set PE (Protection Enable) bit in CR0 (Control Register 0)
    mov cr0, eax

    jmp 08h:protected

align 4
dap:
    db 0x10             ; Packet size
    db 0                ; Reserved
    dw 0x40             ; Number of sectors
    dw 0x0000           ; Destination offset
    dw 0x1000           ; Destination segment (0x10000)
    dq 1                ; Starting sector

boot_drive:
    db 0

gdtr_desc:
    dw gdt_end - gdt - 1
    dd gdt

gdt:
    dq 0

    ;code 
    dw 0xffff ; limit
    dw 0 ; base
    db 0
    db 0x9a ; access byte
    db 0xcf ; limit + flags
    db 0 ; base
    ;data
    dw 0xffff ; limit
    dw 0 ; base
    db 0
    db 0x92 ; access byte
    db 0xcf ; limit + flags
    db 0 ; base
    ;code x64
    dw 0xffff ; limit
    dw 0 ; base
    db 0
    db 0x9a ; access byte
    db 0xaf ; limit + flags
    db 0 ; base

gdt_end:

BITS 32
protected:

    ; mov word [0xB8000], 0x0F50
    ; mov word [0xB8002], 0x0F51
    
    ; update segments to use the new data segment. skip cs since that is set by the far jump
    mov ax, 10h
    mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax

    jmp 0x10000

times 510-($-$$) db 0
dw 0xAA55