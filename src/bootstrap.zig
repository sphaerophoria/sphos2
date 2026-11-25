const std = @import("std");

const Syscall = enum(u32) {
    write = 0,
};

fn syscall(num: Syscall, arg0: u32, arg1: u32) u32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> u32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
          [arg1] "{ecx}" (arg1)
        : .{ .ecx = true, .edx = true, .memory = true });
}

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    _ = syscall(.write, @intFromPtr(to_write.ptr), to_write.len);
}

pub export fn entry() linksection(".entry") callconv(.c) noreturn {
    print("hello from bootstrap exectuable\n", .{});
    while (true) {}
}
