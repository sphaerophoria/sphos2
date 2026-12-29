/* The bootloader will look at kernel and start execution at the symbol
   designated as the entry point. */
ENTRY(_start)

/* Single source of truth for the kernel's virtual/physical offset. start.s
   and kernel.zig both pull this same symbol in rather than hardcoding the
   value themselves - change it here only. */
PHYS_TO_VIRT = 0xffffffff80000000;

/* Tell where the various sections of the object files will be put in the
   final kernel image. */
SECTIONS {
    /* It used to be universally recommended to use 1M as a start offset,
       as it was effectively guaranteed to be available under BIOS systems.
       However, UEFI has made things more complicated, and experimental data
       strongly suggests that 2M is a safer place to load. In 2016, a new
       feature was introduced to the multiboot2 spec to inform bootloaders
       that a kernel can be loaded anywhere within a range of addresses and
       will be able to relocate itself to run from such a loader-selected
       address, in order to give the loader freedom in selecting a span of
       memory which is verified to be available by the firmware, in order to
       work around this issue. This does not use that feature, so 2M was
       chosen as a safer option than the traditional 1M. */
    . = 2M;

    _kernel_start_phys = .;

    .early_text : ALIGN(4K) {
        KEEP(*(.multiboot))
        *(.early_text)
    }

    .early_data : ALIGN(4K) {
        *(.early_data)
    }

    . += PHYS_TO_VIRT;

    /* First put the multiboot header, as it is required to be put very early
       in the image or the bootloader won't recognize the file format. Next
       we'll put the .text section. */
        /* We need to specify KEEP to prevent the linker from removing the
           multiboot section. */
    .text ALIGN(4K) : AT (ADDR (.text) - PHYS_TO_VIRT) {
        *(.text, .text.*)
    }

    /* Read-only data. */
    .rodata ALIGN(4K) : AT(ADDR(.rodata) - PHYS_TO_VIRT) {
        *(.rodata, .rodata.*)
    }

    /* Read-write data (initialized) */
    .data ALIGN(4K) : AT(ADDR(.data) - PHYS_TO_VIRT) {
        *(.data, .data.*)
    }

    /* Read-write data (uninitialized i.e. undefined) */
    .bss ALIGN(4K) : AT(ADDR(.bss) - PHYS_TO_VIRT) {
        *(COMMON)
        *(.bss, .bss.*)
    }

    /* Read-write data (uninitialized i.e. undefined) */
    .eh_frame ALIGN(4K) : AT(ADDR(.eh_frame) - PHYS_TO_VIRT) {
        *(.eh_frame, .eh_frame.*)
    }

    /* Read-write data (uninitialized i.e. undefined) */
    .eh_frame_hdr ALIGN(4K) : AT(ADDR(.eh_frame_hdr) - PHYS_TO_VIRT) {
        *(.eh_frame_hdr, .eh_frame_hdr.*)
    }

    /* FIXME: WE need to ensure that _kernel_end comes after all the default emitted sections */

    _kernel_end_virt = .;
    /* The compiler may produce other sections, by default it will put them
       in a segment with the same name. Simply add stuff here as needed. */
}

