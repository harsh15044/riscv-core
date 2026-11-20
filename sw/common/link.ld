OUTPUT_ARCH(riscv)
ENTRY(_start)

/* The build script supplies these values to both the linker and image converter. */
MEMORY {
    IMEM (rx) : ORIGIN = __cfg_imem_base, LENGTH = __cfg_imem_bytes
    DMEM (rw) : ORIGIN = __cfg_dmem_base, LENGTH = __cfg_dmem_bytes
}
PHDRS {
    code PT_LOAD FLAGS(5);
    data PT_LOAD FLAGS(6);
}
SECTIONS {
    .text : {
        KEEP(*(.text.init))
        *(.text .text.*)
        . = ALIGN(4);
    } > IMEM :code

    /* Loads cannot read IMEM, so strings and other constants belong in DMEM. */
    .rodata : ALIGN(16) { *(.rodata .rodata.* .srodata .srodata.*) } > DMEM :data
    .data : ALIGN(16) { *(.data .data.* .sdata .sdata.*) } > DMEM :data
    .bss (NOLOAD) : ALIGN(16) {
        __bss_start = .;
        *(.bss .bss.* .sbss .sbss.*)
        *(COMMON)
        . = ALIGN(16);
        __bss_end = .;
    } > DMEM :data

    __stack_top = (ORIGIN(DMEM) + LENGTH(DMEM)) & ~15;
    __mmio_base = __cfg_mmio_base;
    __tohost = __mmio_base + 0x10;
    ASSERT(__bss_end + 1024 <= __stack_top, "leave at least 1 KiB for the stack")

    .riscv.attributes 0 : { *(.riscv.attributes) } :NONE
    .rela.dyn 0 : { *(.rela .rela.*) } :NONE
    /DISCARD/ : { *(.comment .note .note.* .eh_frame .eh_frame.*) }
}
