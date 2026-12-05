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

    ; next up we're getting our linear framebuffer info and putting it into lower memory (0x500) to examine later.
    ; Writes 512 bytes to *(es:di)
    xor ax, ax
    mov es, ax
    mov di, 0x500
    mov ah, 0x4f
    mov DWORD [di], '2EBV'
    int 10h
    ; life is too short to spend time detecting errors
    ; #assert (ax == 0x004f)
    ; now we need to loop over the modes until one returns a size that's good.
    ; evaluate up to 256 of them
    mov si, [0x500 + 14]
    mov gs, [0x500 + 16]
    mov ax, 0xfe0
    mov es, ax
    xor di, di

    xor bx, bx
    xor dx, dx
modes_loop:
    mov cx, gs:[si]
    add cx, 1
    jz modes_loop_end
    dec cx
    mov ax, 0x4f01
    int 10h
    ; life is too short to spend time detecting errors
    ; screen size. just pick the biggest one
    cmp dx, es:[di + 6]
    cmovb dx, es:[di + 6]
    cmovb bx, cx
    add di, 256
    jz modes_loop_end
    add si, 2
    jnz modes_loop
    mov ax, gs
    add ax, $1000
    mov gs, ax
    jmp modes_loop
    
modes_loop_end:
    ; bx is the best mode I could find
    or bx, $4000
    mov ax, 0x4f02
    int 10h
    ; life is too short to spend time detecting errors

    ; enable global descriptor table
    cli
    xor ax, ax
    mov es, ax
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
    dw 0x2000           ; Destination segment (0x20000)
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

    
    ; update segments to use the new data segment. skip cs since that is set by the far jump
    mov ax, 10h
    mov ds, ax
	mov es, ax
	mov fs, ax
	mov gs, ax
	mov ss, ax

    jmp 0x20000

dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0
dq 0

times 510-($-$$) db 0
dw 0xAA55
