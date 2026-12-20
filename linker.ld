ENTRY(kmain)

SECTIONS
{
    . = 0x00100000;

    .text ALIGN(16) :
    {
        KEEP(*(.text.kmain))
        *(.text .text.*)
    }
    .usermode_text ALIGN(4096) :
    {
        *(.usermode_text .usermode_text.*)
    }

    .usermode_data ALIGN(4096) :
    {
        *(.usermode_data .usermode_data.*)
    }

    .rodata ALIGN(4096) :
    {
        _rodata_section_start = .;
        *(.rodata .rodata.*)

        _usermode_text_start_value = .;
        QUAD(ADDR(.usermode_text))
        _usermode_data_start_value = .;
        QUAD(ADDR(.usermode_data))
        _rodata_start_value = .;
        QUAD(ADDR(.rodata))
    }

    .data ALIGN(16) :
    {
        *(.data .data.*)
    }

    .bss ALIGN(16) :
    {
        __bss_start = .;
        *(.bss .bss.*)
        *(COMMON)
        BYTE(0);
        . = ALIGN(0x1000);
        __bss_end = .;
    }

    /* Keep the heap at this address in RAM without storing its zero bytes in the image. */
    .kheap ALIGN(4096) (NOLOAD) :
    {
        *(.kheap .kheap.*)
    }
    /* Area used for volatile MMIO */
    . = 0x10000000 - 0x200000;
    .volatile_super (NOLOAD) :
    {
        *(.volatile_super .volatile_super.*)
    }
    

    /DISCARD/ :
    {
        *(.comment)
        *(.note*)
        *(.eh_frame*)
    }
}
