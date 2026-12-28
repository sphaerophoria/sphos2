ENTRY(entry)

SECTIONS {
    . = 0x2000;

    /* offset in binary is 0, but virtual address is 0x1000) */
    .entry ALIGN(4K) : AT (ADDR (.entry) - 0x1000) {
        *(.entry)
    }

    /* First put the multiboot header, as it is required to be put very early
       in the image or the bootloader won't recognize the file format. Next
       we'll put the .text section. */
    .text ALIGN(4K) : AT (ADDR (.text) - 0x1000) {
        /* We need to specify KEEP to prevent the linker from removing the
           multiboot section. */
        *(.text)
    }

    /* Read-only data. */
    .rodata ALIGN(4K) : AT(ADDR(.rodata) - 0x1000) {
        *(.rodata)
    }

    /* Read-write data (initialized) */
    .data ALIGN(4K) : AT(ADDR(.data) - 0x1000) {
        *(.data)
    }

    /* Read-write data (uninitialized i.e. undefined) */
    .bss ALIGN(4K) : AT(ADDR(.bss) - 0x1000) {
        *(COMMON)
        *(.bss)
    }

    /* The compiler may produce other sections, by default it will put them
       in a segment with the same name. Simply add stuff here as needed. */
}

