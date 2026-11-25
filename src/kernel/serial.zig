const std = @import("std");
const io = @import("../io.zig");
const outb = io.outb;
const inb = io.inb;

const port = 0x3F8;

pub fn init() void {
    outb(port + 1, 0x00); // Disable all interrupts
    outb(port + 0, 0x03); // Set divisor to 3 (lo byte) 38400 baud
    outb(port + 1, 0x00); //                  (hi byte)
    outb(port + 3, 0x03); // 8 bits, no parity, one stop bit
    outb(port + 2, 0xC7); // Enable FIFO, clear them, with 14-byte threshold
    outb(port + 4, 0x0B); // IRQs enabled, RTS/DSR set
    outb(port + 4, 0x1E); // Set in loopback mode, test the serial chip
    outb(port + 0, 0xAE); // Test serial chip (send byte 0xAE and check if serial returns same byte)

    // Check if serial is faulty (i.e: not same byte as sent)
    if (inb(port + 0) != 0xAE) {
        asm volatile ("hlt");
    }

    // If serial is not faulty set it in normal operation mode
    // (not-loopback with IRQs enabled and OUT#1 and OUT#2 bits enabled)
    outb(port + 4, 0x0F);
}

fn isTransmitEmpty() bool {
    return (inb(port + 5) & 0x20) == 0x20;
}

pub fn write(c: u8) void {
    while (!isTransmitEmpty()) {}

    outb(port, c);
}

pub fn writeAll(bytes: []const u8) void {
    for (bytes) |c| write(c);
}

pub fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    writeAll(to_write);
}
