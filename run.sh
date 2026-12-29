#!/usr/bin/env bash
qemu-system-x86_64 -m 1G -kernel ./zig-out/bin/kernel32.elf -initrd ./zig-out/bin/bootstrap.elf -serial stdio -no-reboot -no-shutdown
