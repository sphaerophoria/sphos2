.section .early_text
.global _start
.type _start, @function
_start:
	mov $stack_bytes, %ecx
	add $(16 * 1024), %ecx
	sub $(1 << 31), %ecx
	movl %ecx, %esp
	movl %esp, %ebp
	push %ebx
	push %eax
	mov $early_kmain, %ecx
	call *%ecx
