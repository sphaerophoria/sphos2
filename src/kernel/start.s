.code32
.equ STACK_SIZE, 16 * 1024

// PHYS_TO_VIRT is defined once in linker.ld; referenced here by relocation.
//.equ PHYS_TO_VIRT, 0x80000000

.section .early_data,"aw"
.align 4096
init_pml4: // Each represents 512G
.rept 512
	.quad 0
.endr
.align 4096
init_virt_pdpt: // Each represents 1G
.rept 510
	.quad 0
.endr
	.quad 0x83
	.quad 0
init_phys_pdpt: // Each represents 1G
	.quad 0x83
.rept 511
	.quad 0
.endr

.section .early_text
.global _start
.type _start, @function
_start:
	// set up page tables
	mov $0x3, %ecx
	or $init_virt_pdpt, %ecx
	mov %ecx, init_pml4 + 511 * 8

	mov $0x3, %ecx
	or $init_phys_pdpt, %ecx
	mov %ecx, init_pml4

	// Enter long mode
	mov $0b10100000, %ecx
	mov %ecx, %cr4

	mov $init_pml4,%ecx
	mov %ecx, %cr3

	// https://wiki.osdev.org/CPU_Registers_x86-64#IA32_EFER
	// https://www.felixcloutier.com/x86/rdmsr

	mov $0xC0000080, %ecx
	rdmsr

	// LME bit
	or $0x00000100, %eax
	wrmsr

	// Enable paging and prootection
	mov %cr0, %ebx
	or $0x80000001,%ebx
	mov %ebx, %cr0

	cli
	lgdt gdt_pointer
	ljmp $0x0008, $long_start

	//mov $(stack_bytes + STACK_SIZE), %ecx
	//sub $PHYS_TO_VIRT, %ecx
	//movl %ecx, %esp
	//movl %esp, %ebp
	//push %ebx
	//push %eax
	//mov $early_kmain, %ecx
	//call *%ecx


.code64

.section .early_text
long_start:
	mov $(stack_bytes + STACK_SIZE), %rsp
	mov %rsp, %rbp
	mov $kmain, %rcx
	call *%rcx
	ret

.section .text
.global rebaseStack
.type rebaseStack, @function
rebaseStack:
	//mov $PHYS_TO_VIRT, %eax
	//add %eax, %esp
	//add %eax, %ebp
	ret


.section .early_data
gdt:
gdt_null:
    .quad 0x0000000000000000             // Null Descriptor - should be present.

gdt_code:
    .quad 0x00209A0000000000             // 64-bit code descriptor (exec/read).
    .quad 0x0000920000000000             // 64-bit data descriptor (read/write).

.align 4
    .word 0                              // Padding to make the "address of the GDT" field aligned on a 4-byte boundary

gdt_pointer:
    .word . - gdt - 1                    // 16-bit Size (Limit) of GDT.
    .long gdt                            // 32-bit Base Address of GDT. (CPU will zero extend to 64-bit)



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
