const std = @import("std");

const content = "hello\n";

fn outb(port: u16, val: u8) void {
    // FIXME: Might want to force immediate port if port <= 255
    asm volatile (
        "outb %[val], %[port]"
        :
        : [port] "{dx}" (port),
        [val] "{al}" (val)
        : .{ .memory = true}
    );
}

fn inb(port: u16) u8 {
    // FIXME: Might want to force immediate port if port <= 255
    return asm volatile (
        "inb %[port], %[val]"
        : [val] "={al}" (-> u8)
        : [port] "{dx}" (port),
        : .{ .memory = true}
    );
}

const serial_port = 0x3F8;
fn isTransmitEmpty() bool {
   return (inb(serial_port + 5) & 0x20) == 0x20;
}

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    for (to_write) |c| {
        writeSerial(c);
    }
}

fn writeSerial(c: u8) void {
   while (!isTransmitEmpty()) {}

   outb(serial_port,c);
}

pub export fn entry() linksection(".entry") callconv(.c) void {
    print("hello from bootstrap exectuable\n", .{});
}
