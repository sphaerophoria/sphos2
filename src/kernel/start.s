.equ STACK_SIZE, 16 * 1024

// PHYS_TO_VIRT is defined once in linker.ld; referenced here by relocation.

.section .early_text
.global _start
.type _start, @function
_start:
	mov $(stack_bytes + STACK_SIZE), %ecx
	sub $PHYS_TO_VIRT, %ecx
	movl %ecx, %esp
	movl %esp, %ebp
	push %ebx
	push %eax
	mov $early_kmain, %ecx
	call *%ecx

.section .text
.global rebaseStack
.type rebaseStack, @function
rebaseStack:
	mov $PHYS_TO_VIRT, %eax
	add %eax, %esp
	add %eax, %ebp
	ret

.section .bss
.align 16
stack_bytes:
	.skip STACK_SIZE
.global stack_top_virt
stack_top_virt:
