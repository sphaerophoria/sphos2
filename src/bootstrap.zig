const std = @import("std");
const api = @import("kernel/api.zig");
const MapAlloc = @import("bootstrap/MapAlloc.zig");

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    api.write(to_write);
}

const test_exe = @embedFile("bootstrap/bootstrap_loader");

fn loadProcess(ma: *MapAlloc) !void {
    const cp = ma.checkpoint();
    defer ma.restore(cp);

    var reader = std.Io.Reader.fixed(test_exe);
    const hdr = try std.elf.Header.read(&reader);
    // FIXME: LOL someone today taught us about program headers and PT_LOAD
    var it = hdr.iterateSectionHeadersBuffer(test_exe);

    var mapped_buf: [16][2]u32 = undefined;
    var mapped = std.ArrayList([2]u32).initBuffer(&mapped_buf);

    var segment_offsets_buf: [16]u32 = undefined;
    var segment_sizes_buf: [16]u32 = undefined;
    var segment_virt_addrs_buf: [16]u32 = undefined;

    var segment_offsets = std.ArrayList(u32).initBuffer(&segment_offsets_buf);
    var segment_sizes = std.ArrayList(u32).initBuffer(&segment_sizes_buf);
    var segment_virt_addrs = std.ArrayList(u32).initBuffer(&segment_virt_addrs_buf);

    while (try it.next()) |sh| {
        // FIXME: check for sh_nobits and memset instead of copy
        if (sh.sh_addr != 0) {
            try mapped.appendBounded(try ma.allocRange(@intCast(sh.sh_size)));
            try segment_offsets.appendBounded(@intCast(sh.sh_offset));
            try segment_sizes.appendBounded(@intCast(sh.sh_size));
            try segment_virt_addrs.appendBounded(@intCast(sh.sh_addr));
        }
    }

    try api.mapMany(mapped.items);

    for (mapped.items, segment_offsets.items, segment_sizes.items) |dst_range, offs, size| {
        const dst: [*]u8 = @ptrFromInt(dst_range[0]);
        @memcpy(dst[0..size], test_exe[offs..][0..size]);
    }

    print("Mapped elf into process space\n", .{});
}

pub export fn entry() linksection(".entry") callconv(.c) noreturn {
    main() catch |e| {
        print("{t}\n", .{e});
    };
    while (true) {}
}

fn printError(e: anyerror) void {
    const name = @errorName(e);
    print("failed {*} {t}\n", .{name.ptr, e});
}

pub fn main() !void {
    print("hello from bootstrap exectuable\n", .{});
    var meminfo = try api.getMeminfo();
    print("Meminfo {any}\n", .{meminfo});

    var ma = MapAlloc.init(&meminfo);

    loadProcess(&ma) catch |e| {
        printError(e);
    };

    print("hello world again\n", .{});
}

