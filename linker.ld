ENTRY(kmain)

SECTIONS
{
    . = 0x00100000;

    .text : ALIGN(16)
    {
        KEEP(*(.text.kmain))
        *(.text .text.*)
    }

    .rodata : ALIGN(16)
    {
        *(.rodata .rodata.*)
    }

    .data : ALIGN(16)
    {
        *(.data .data.*)
    }

    .bss : ALIGN(16)
    {
        __bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        BYTE(0);
        . = ALIGN(0x1000);
        __bss_end = .;
    }

    /* Keep the heap at this address in RAM without storing its zero bytes in the image. */
    .kheap (NOLOAD) : ALIGN(4096)
    {
        *(.kheap .kheap.*)
    }

    /DISCARD/ :
    {
        *(.comment)
        *(.note*)
        *(.eh_frame*)
    }
}
