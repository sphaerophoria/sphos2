ENTRY(entry)

SECTIONS {
    . = 0x1000;

    .entry ALIGN(4K) : AT (ADDR (.entry)) {
        *(.entry)
    }

    /* First put the multiboot header, as it is required to be put very early
       in the image or the bootloader won't recognize the file format. Next
       we'll put the .text section. */
    .text ALIGN(4K) : AT (ADDR (.text)) {
        /* We need to specify KEEP to prevent the linker from removing the
           multiboot section. */
        *(.text)
    }

    /* Read-only data. */
    .rodata ALIGN(4K) : AT(ADDR(.rodata)) {
        *(.rodata)
    }

    /* Read-write data (initialized) */
    .data ALIGN(4K) : AT(ADDR(.data)) {
        *(.data)
    }

    /* Read-write data (uninitialized i.e. undefined) */
    .bss ALIGN(4K) : AT(ADDR(.bss)) {
        *(COMMON)
        *(.bss)
    }

    /* The compiler may produce other sections, by default it will put them
       in a segment with the same name. Simply add stuff here as needed. */
}

