BITS 32
BASE equ 0x10000
ORG BASE

_start:
    cli
start:
    ; display some letters for fun
    mov word [0xB8000], 0x0F50
    mov word [0xB8002], 0x0F51

    ; enable PAE
    mov edx, cr4
    or edx, (1<<5)
    mov cr4, edx

    ; set long mode enable (bit 8 of MSR 0xC0000080)
    mov ecx, 0xC0000080
    rdmsr
    or  eax, (1 << 8)
    wrmsr

    ; pick level 4 page table
    lea eax, page_map_lv_4
    mov cr3, eax

    ; enable paging
    mov ecx, cr0
    or ecx, (1 << 31) | (1 << 0)
    mov cr0, ecx

    mov ax, 0x10
    mov ds, ax
    mov es, ax
    mov fs, ax
    mov gs, ax
    jmp 0x18:reloadCS

BITS 64
default rel
reloadCS:

    xor rax, rax
    mov rax, 0xB8004
    mov word [rax], 0x0F59

    ; we are in 64 bit mode. Cool.

    ; hlt
    ; jmp reloadCS

    ; Find the AHCI BAR and identity-map its MMIO range uncached.
    call find_ahci_mmio
    jc ahci_mmio_fail
    mov r12, rax                 ; Physical MMIO base
    mov r13, rdx                 ; MMIO range size
    mov r14, rax
    and r14, -0x200000            ; First 2 MiB page covering the range
    lea r15, [r12 + r13]         ; End of MMIO range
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
    dq (0x7F << 21) | 0x183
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

times 0x8000-($-$$) db 0
