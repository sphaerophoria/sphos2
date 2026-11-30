const std = @import("std");

pub fn main() !void {
    const res = std.os.linux.open("zig-out/bin/bootstrap.elf", .{}, 0);
    const fd: i32 = switch (std.os.linux.errno(res))  {
        .SUCCESS => @intCast(res),
        else =>  return error.Open,
    };
    // FIXME: Cast to int or something
    const ptr = std.os.linux.mmap(null, 4 * 1024 * 1024, .{ .EXEC = true, .READ = true, .WRITE = true }, .{ .TYPE = .PRIVATE}, fd, 0);
    const entry: *fn() callconv(.c) void  = @ptrFromInt(ptr + 0x1000);
    entry();
}
