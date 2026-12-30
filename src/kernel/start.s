.code32
.equ STACK_SIZE, 16 * 1024

// PHYS_TO_VIRT is defined once in linker.ld; referenced here by relocation.
//.equ PHYS_TO_VIRT, 0x80000000

.include "constants.s"

.section .early_text
.global _start
.type _start, @function
_start:
	// Move multiboot parameters into x86_64 systemv paramter registers
	// PLEASE DON'T OVERWRITE :)
	mov %eax, %edi
	mov %ebx, %esi

	// Enter long mode
	mov $INIT_CR4, %ecx
	mov %ecx, %cr4

	mov $init_pml4,%ecx
	mov %ecx, %cr3

	// EFER (https://wiki.osdev.org/CPU_Registers_x86-64#IA32_EFER)
	mov $0xC0000080, %ecx
	rdmsr

	// LME bit
	or $EFER_IA32_ENABLE, %eax
	wrmsr

	// Enable paging and protection
	mov %cr0, %eax
	or $CR0_PAGING_ENABLE,%eax
	mov %eax, %cr0

	cli
	lgdt gdt_pointer
	ljmp $0x0008, $long_start

.code64

.section .early_text
long_start:
	mov $0x010, %ax
	mov %ax, %ds
	mov %ax, %es
	mov %ax, %fs
	mov %ax, %gs
	mov %ax, %ss

	mov $(stack_bytes + STACK_SIZE), %rsp
	mov %rsp, %rbp
	mov $kmain, %rcx
	call *%rcx
	ret

.section .bss
.align 16
stack_bytes:
	.skip STACK_SIZE
.global stack_top_virt
stack_top_virt:

// Allocate 2 4k tables
// 1st is P4ML I.e. 512G segements of memory. All invalid except first which points to the second 4k table
// 2nd is PDTP which can map 1G of physical memory to higher half
// Work with constraint that kernel and all multiboot info < 1G
// Jump to long mode (zig kmain)

// attribute: codecat69 twitch
//objcopy -O elf32-i386 $< $@`
