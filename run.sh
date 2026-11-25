#!/usr/bin/env bash
qemu-system-i386 -m 1G -kernel ./zig-out/bin/kernel.elf -initrd ./zig-out/bin/bootstrap.elf -serial stdio -no-reboot -no-shutdown
