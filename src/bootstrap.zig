const std = @import("std");
const api = @import("kernel/api.zig");

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    _ = api.write(to_write);
}

pub export fn entry() linksection(".entry") callconv(.c) noreturn {
    main() catch |e| {
        print("{t}\n", .{e});
    };
    while (true) {}
}

fn main() !void {
    print("hello from bootstrap exectuable\n", .{});
    const meminfo = try api.getMeminfo();
    print("Meminfo {any}\n", .{meminfo});
}
