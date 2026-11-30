; Include this file inside an existing 64-bit executable section.
; The surrounding source must already have BITS 64 set.
;
; Calling convention (System V AMD64):
;   EDI = firstSector (LBA, non-negative)
;   ESI = nsectors (positive)
;   RDX = dest_addr (4 KiB aligned)
;
; Returns EAX=0 on success, nonzero on error. A caller may ignore EAX if
; treating the routine as a void function.
;
; load_sectors_boot is a no-argument entry point: it reads SECTOR_COUNT
; sectors from LBA 65 to physical/virtual address 0x100000, then jumps there.
;
; Requirements/assumptions:
; - CPL0, x86-64 mode, identity-mapped stack, destination, and AHCI BAR.
; - Stack workspace and destination are RAM below 4 GiB and are not aliased.
; - AHCI BAR5 is assigned, identity mapped, and mapped uncached.
; - PCI config mechanism #1 (0xCF8/0xCFC) is available.
; - IOMMU is disabled or permits identity DMA mappings.
; - SATA disk supports LBA48 and READ DMA EXT.

%ifndef SECTOR_COUNT
    %define SECTOR_COUNT 1024
%endif
%ifndef AHCI_TIMEOUT
    %define AHCI_TIMEOUT 100000000
%endif
%define LS_MAX_SECTORS_CMD 8192       ; 4 MiB maximum for one AHCI PRD

%if SECTOR_COUNT < 1
    %error "SECTOR_COUNT must be positive"
%endif
%if SECTOR_COUNT > 0x7fffffff
    %error "SECTOR_COUNT must fit in a positive signed 32-bit int"
%endif

; void load_sectors(int firstSector, int nsectors, align(4096) byte *dest_addr)
load_sectors:
    ; Validate arguments before touching callee-saved registers.
    test edi, edi
    js ls_bad_args
    test esi, esi
    jle ls_bad_args
    test rdx, 0xfff
    jnz ls_bad_args

    ; dest_end = dest_addr + nsectors * 512; DMA addresses must be < 4 GiB.
    mov eax, esi                  ; zero-extend the 32-bit int argument
    shl rax, 9
    add rax, rdx
    jc ls_bad_args
    mov rcx, 0x100000000
    cmp rax, rcx
    ja ls_bad_args

    ; Preserve the SysV callee-saved registers.
    push rbp
    push rbx
    push r12
    push r13
    push r14
    push r15
    mov rbp, rsp

    mov r12d, edi                 ; current LBA
    mov r13d, esi                 ; sectors remaining
    mov r14, rdx                  ; current destination
    mov r15, rax                  ; destination end, for overlap checking

    ; Reserve a 1 KiB-aligned AHCI DMA workspace below the saved registers.
    ; Layout: command list [0x000,0x400), RFIS [0x400,0x500),
    ; command table [0x500,0x600). The 0x800 gap avoids overlap with saved regs.
    and rsp, -1024
    sub rsp, 0x800
    mov rbx, rsp                  ; workspace / command-list base

    ; Reject overlap with this routine's stack allocation (workspace, saved
    ; registers, and return address). The entire stack range must be DMAable.
    lea rax, [rbp + 56]
    cmp rax, rcx
    ja ls_bad_args_stack
    cmp r14, rax
    jae ls_no_overlap
    cmp r15, rbx
    jbe ls_no_overlap
    jmp ls_bad_args_stack
ls_no_overlap:

    ; Search PCI segment 0 for an AHCI controller (class 01h/06h/01h).
    xor r8d, r8d                  ; bus
ls_pci_bus:
    xor r9d, r9d                  ; device
ls_pci_device:
    xor r10d, r10d               ; function
ls_pci_function:
    mov edi, r8d
    mov esi, r9d
    mov edx, r10d
    mov ecx, 8                    ; class/revision dword
    call ls_pci_read32
    and eax, 0xffffff00
    cmp eax, 0x01060100
    je ls_pci_found

    inc r10d
    cmp r10d, 8
    jb ls_pci_function
    inc r9d
    cmp r9d, 32
    jb ls_pci_device
    inc r8d
    cmp r8d, 256
    jb ls_pci_bus
    mov eax, 3
    jmp ls_return

ls_pci_found:
    ; BAR5 (ABAR) must be an assigned 32-bit memory BAR.
    mov edi, r8d
    mov esi, r9d
    mov edx, r10d
    mov ecx, 0x24
    call ls_pci_read32
    test eax, 1                    ; I/O BAR
    jnz ls_bad_bar
    mov edx, eax
    and edx, 6                     ; Reject 64-bit/reserved memory BAR types
    jnz ls_bad_bar
    and eax, 0xfffffff0
    test eax, eax
    jz ls_bad_bar
    mov r15, rax                   ; HBA MMIO base (identity mapped)

    ; Enable PCI memory decoding and bus mastering.
    mov edi, r8d
    mov esi, r9d
    mov edx, r10d
    mov ecx, 4
    call ls_pci_read32
    or ax, 6
    mov r11w, ax
    mov eax, r8d
    shl eax, 16
    mov edx, r9d
    shl edx, 11
    or eax, edx
    mov edx, r10d
    shl edx, 8
    or eax, edx
    or eax, 0x80000004
    mov dx, 0xcf8
    out dx, eax
    mov dx, 0xcfc
    mov ax, r11w
    out dx, ax

    ; Optional BIOS/OS handoff.
    mov eax, [r15 + 0x24]          ; CAP2
    test eax, 1                    ; BOH supported?
    jz ls_handoff_done
    mov dword [r15 + 0x28], 2      ; BOHC.OOS = 1
    mov ecx, AHCI_TIMEOUT
ls_handoff_wait:
    mov eax, [r15 + 0x28]
    test eax, 0x11                 ; Wait for BOS=0 and BB=0
    jz ls_handoff_done
    dec ecx
    jnz ls_handoff_wait
    mov eax, 5
    jmp ls_return

ls_handoff_done:
    ; Enable AHCI mode, with HBA interrupts disabled (polling).
    mov eax, [r15 + 0x04]          ; GHC
    and eax, 0xfffffffe            ; IE = 0
    or eax, 0x80000000             ; AE = 1
    mov [r15 + 0x04], eax

    ; Find the first implemented, connected ATA port.
    mov r8d, [r15 + 0x0c]          ; PI bitmap
    xor r9d, r9d                   ; port number
ls_port_scan:
    cmp r9d, 32
    jae ls_no_disk
    bt r8d, r9d
    jnc ls_port_next
    mov eax, r9d
    shl rax, 7
    lea rdi, [r15 + rax + 0x100]
    mov eax, [rdi + 0x28]          ; PxSSTS
    and eax, 0x0f
    cmp eax, 3                     ; DET=3
    jne ls_port_next
    cmp dword [rdi + 0x24], 0x00000101 ; PxSIG = ATA
    je ls_port_found
ls_port_next:
    inc r9d
    jmp ls_port_scan

ls_port_found:
    mov r15, rdi                   ; Selected port register base

    ; Stop command engine: ST=0, wait CR=0, FRE=0, wait FR=0.
    and dword [r15 + 0x18], 0xfffffffe
    mov ecx, AHCI_TIMEOUT
ls_stop_cr_wait:
    test dword [r15 + 0x18], 0x8000 ; CR
    jz ls_stop_fre
    dec ecx
    jnz ls_stop_cr_wait
    mov eax, 7
    jmp ls_return
ls_stop_fre:
    and dword [r15 + 0x18], 0xffffffef
    mov ecx, AHCI_TIMEOUT
ls_stop_fr_wait:
    test dword [r15 + 0x18], 0x4000 ; FR
    jz ls_port_stopped
    dec ecx
    jnz ls_stop_fr_wait
    mov eax, 7
    jmp ls_return

ls_port_stopped:
    ; Program command list and received-FIS addresses.
    mov [r15 + 0x00], ebx          ; PxCLB
    mov dword [r15 + 0x04], 0      ; PxCLBU
    lea rax, [rbx + 0x400]
    mov [r15 + 0x08], eax          ; PxFB
    mov dword [r15 + 0x0c], 0      ; PxFBU
    mov dword [r15 + 0x14], 0      ; PxIE
    mov dword [r15 + 0x10], -1     ; Clear PxIS (W1C)
    mov dword [r15 + 0x30], -1     ; Clear PxSERR (W1C)

    ; Clear the command list, received-FIS area, and command table.
    mov rdi, rbx
    xor eax, eax
    mov ecx, 0x600 / 8
    cld
    rep stosq

    ; Command slot 0 -> command table at workspace + 0x500.
    lea rax, [rbx + 0x500]
    mov [rbx + 8], rax              ; CTBA/CTBAU
    mov dword [rbx + 0], 0x00010005 ; CFL=5 DWORDs, PRDTL=1

    ; Start FIS receive engine, wait FR=1, then start command engine, wait CR=1.
    or dword [r15 + 0x18], 0x10     ; FRE
    mov ecx, AHCI_TIMEOUT
ls_start_fr_wait:
    test dword [r15 + 0x18], 0x4000
    jnz ls_start_fr_done
    dec ecx
    jnz ls_start_fr_wait
    mov eax, 8
    jmp ls_stop_for_return
ls_start_fr_done:
    or dword [r15 + 0x18], 1       ; ST
    mov ecx, AHCI_TIMEOUT
ls_start_cr_wait:
    test dword [r15 + 0x18], 0x8000
    jnz ls_start_cr_done
    dec ecx
    jnz ls_start_cr_wait
    mov eax, 13
    jmp ls_stop_for_return

ls_start_cr_done:
ls_read_loop:
    test r13d, r13d
    jz ls_read_complete

    ; One PRD can describe at most 4 MiB (8192 512-byte sectors).
    mov eax, r13d
    cmp eax, LS_MAX_SECTORS_CMD
    jbe ls_chunk_ready
    mov eax, LS_MAX_SECTORS_CMD
ls_chunk_ready:
    mov r8d, eax                   ; sectors this command
    mov r9d, eax
    shl r9d, 9                     ; bytes this command

    ; Build Register H2D FIS for READ DMA EXT (25h).
    lea r10, [rbx + 0x500]
    mov dword [r10 + 0], 0x00258027 ; Type=27h, C=1, command=25h
    mov eax, r12d
    mov edx, eax
    and eax, 0x00ffffff
    or eax, 0x40000000             ; LBA mode, device 0
    mov [r10 + 4], eax
    shr edx, 24
    mov [r10 + 8], edx             ; LBA[47:24], feature high=0
    mov word [r10 + 12], r8w       ; Sector count
    mov dword [r10 + 14], 0        ; ICC, control, reserved

    ; PRDT entry at command-table offset 0x80.
    lea r11, [rbx + 0x580]
    mov [r11], r14                 ; DBA/DBAU
    mov dword [r11 + 8], 0         ; Reserved
    mov eax, r9d
    dec eax
    or eax, 0x80000000             ; IOC, DBC = byte_count - 1
    mov [r11 + 12], eax
    mov dword [rbx + 4], 0         ; Clear PRDBC

    ; Clear stale status and wait for task-file readiness.
    mov dword [r15 + 0x10], -1
    mov dword [r15 + 0x30], -1
    mov ecx, AHCI_TIMEOUT
ls_tfd_wait:
    mov eax, [r15 + 0x20]          ; PxTFD
    test eax, 0x21                 ; ERR or DF
    jnz ls_command_error
    test eax, 0x88                 ; BSY or DRQ
    jz ls_tfd_ready
    dec ecx
    jnz ls_tfd_wait
    mov eax, 9
    jmp ls_stop_for_return

ls_tfd_ready:
    test dword [r15 + 0x38], 1     ; Slot 0 busy?
    jnz ls_command_timeout
    mfence
    mov dword [r15 + 0x38], 1      ; PxCI: issue slot 0
    mov ecx, AHCI_TIMEOUT
ls_ci_wait:
    test dword [r15 + 0x38], 1
    jz ls_ci_done
    dec ecx
    jnz ls_ci_wait
    jmp ls_command_timeout

ls_ci_done:
    mfence                         ; Order DMA completion before reading results
    mov eax, [r15 + 0x10]          ; PxIS error indications
    test eax, 0x7f000000
    jnz ls_command_error
    mov eax, [r15 + 0x20]          ; PxTFD
    test eax, 0x21
    jnz ls_command_error
    cmp dword [rbx + 4], r9d       ; PRDBC must match requested bytes
    jne ls_short_transfer

    add r14, r9
    add r12d, r8d
    sub r13d, r8d
    jmp ls_read_loop

ls_read_complete:
    xor eax, eax
    jmp ls_stop_for_return

ls_bad_args_stack:
    mov eax, 1
    jmp ls_return
ls_bad_args:
    mov eax, 1
    ret
ls_bad_bar:
    mov eax, 4
    jmp ls_return
ls_no_disk:
    mov eax, 6
    jmp ls_return
ls_command_timeout:
    mov eax, 10
    jmp ls_stop_for_return
ls_command_error:
    mov eax, 11
    jmp ls_stop_for_return
ls_short_transfer:
    mov eax, 12

; Do not return the stack-backed DMA workspace until both AHCI engines stop.
; If either engine cannot stop, halt rather than risk later DMA into reused stack.
ls_stop_for_return:
    mov r13d, eax                 ; Preserve result across shutdown
    and dword [r15 + 0x18], 0xfffffffe ; ST = 0
    mov ecx, AHCI_TIMEOUT
ls_exit_cr_wait:
    test dword [r15 + 0x18], 0x8000
    jz ls_exit_clear_fre
    dec ecx
    jnz ls_exit_cr_wait
    jmp ls_dma_fatal
ls_exit_clear_fre:
    and dword [r15 + 0x18], 0xffffffef ; FRE = 0
    mov ecx, AHCI_TIMEOUT
ls_exit_fr_wait:
    test dword [r15 + 0x18], 0x4000
    jz ls_exit_done
    dec ecx
    jnz ls_exit_fr_wait
    jmp ls_dma_fatal
ls_exit_done:
    mov eax, r13d
    jmp ls_return

ls_dma_fatal:
    cli
    hlt
    jmp ls_dma_fatal

ls_return:
    mov rsp, rbp
    pop r15
    pop r14
    pop r13
    pop r12
    pop rbx
    pop rbp
    ret

; PCI configuration mechanism #1 read helper.
; Inputs: EDI=bus, ESI=device, EDX=function, ECX=register offset.
; Output: EAX=dword. Preserves R8-R10; clobbers R11, EDX.
ls_pci_read32:
    mov eax, edi
    shl eax, 16
    mov r11d, esi
    shl r11d, 11
    or eax, r11d
    mov r11d, edx
    shl r11d, 8
    or eax, r11d
    mov r11d, ecx
    and r11d, 0xfc
    or eax, r11d
    or eax, 0x80000000
    mov dx, 0xcf8
    out dx, eax
    mov dx, 0xcfc
    in eax, dx
    ret

; No-argument boot entry point. On success it never returns.
load_sectors_boot:
    mov edi, 65
    mov esi, SECTOR_COUNT
    mov edx, 0x100000
    call load_sectors
    test eax, eax
    jnz ls_boot_halt
    mov eax, 0x100000
    cli
    mov rsp, 0x10000000
    call rax

ls_boot_halt:
    cli
    hlt
    jmp ls_boot_halt

find_ahci_mmio:
    push rsi
    push rdi
    xor r8d, r8d                ; Bus

.bus:
    xor r9d, r9d                ; Device

.dev:
    mov eax, 0x80000000
    mov ecx, r8d
    shl ecx, 16
    or eax, ecx
    mov ecx, r9d
    shl ecx, 11
    or eax, ecx
    mov r10d, eax               ; Function 0 config address

    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    cmp ax, 0xFFFF
    je .next_dev

    ; Check class code: 01:06:01 (AHCI)
    mov eax, r10d
    or eax, 8
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    and eax, 0xFFFFFF00
    cmp eax, 0x01060100
    je .found_fn0

    ; Check multifunction bit
    mov eax, r10d
    or eax, 0x0C
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    test eax, 0x00800000
    jz .next_dev

    mov esi, 1

.func:
    mov eax, esi
    shl eax, 8
    add eax, r10d
    mov edi, eax                ; Function config address

    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    cmp ax, 0xFFFF
    je .next_func

    mov eax, edi
    or eax, 8
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx
    and eax, 0xFFFFFF00
    cmp eax, 0x01060100
    je .found

.next_func:
    inc esi
    cmp esi, 8
    jb .func

.next_dev:
    inc r9d
    cmp r9d, 32
    jb .dev

    inc r8d
    cmp r8d, 256
    jb .bus

    jmp .fail

.found_fn0:
    mov edi, r10d

.found:
    ; Read BAR5
    mov eax, edi
    or eax, 0x24
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in eax, dx

    ; Require 32-bit, non-prefetchable memory BAR
    test eax, 1
    jnz .fail
    mov ecx, eax
    and ecx, 0x0E
    jnz .fail
    test eax, 8
    jnz .fail

    and eax, 0xFFFFFFF0
    jz .fail
    mov r10d, eax               ; Save physical base

    ; Save PCI command register
    mov eax, edi
    or eax, 4
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    in ax, dx
    movzx r8d, ax

    ; Temporarily disable memory decoding and bus mastering
    and ax, 0xFFF9
    out dx, ax

    ; Probe BAR size
    mov eax, edi
    or eax, 0x24
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    mov eax, 0xFFFFFFFF
    out dx, eax
    in eax, dx
    mov r9d, eax

    ; Restore BAR5
    mov eax, edi
    or eax, 0x24
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    mov eax, r10d
    out dx, eax

    ; Restore PCI command register
    mov eax, edi
    or eax, 4
    mov dx, 0xCF8
    out dx, eax
    mov dx, 0xCFC
    mov ax, r8w
    out dx, ax

    ; Calculate size = ~(mask & ~0xF) + 1
    and r9d, 0xFFFFFFF0
    not r9d
    inc r9d

    test r9d, r9d
    jz .fail
    cmp r9d, 0x200
    jb .fail

    ; Verify power-of-two size
    mov ecx, r9d
    dec ecx
    test ecx, r9d
    jnz .fail

    ; Return
    mov eax, r10d               ; Base
    mov edx, r9d                ; Size
    clc
    pop rdi
    pop rsi
    ret

.fail:
    xor eax, eax
    xor edx, edx
    stc
    pop rdi
    pop rsi
    ret