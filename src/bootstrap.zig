const std = @import("std");
const api = @import("kernel/api.zig");
const MapAlloc = @import("bootstrap/MapAlloc.zig");

const Syscall = api.Syscall;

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
            const last = mapped.items[mapped.items.len - 1];
            print("addr 0x{x} offs 0x{x} size 0x{x} 0x{x}\n", .{sh.sh_addr, sh.sh_offset, sh.sh_size, last[1] - last[0]});
            try segment_offsets.appendBounded(@intCast(sh.sh_offset));
            try segment_sizes.appendBounded(@intCast(sh.sh_size));
            try segment_virt_addrs.appendBounded(@intCast(sh.sh_addr));
        }
    }

    print("about to map\n", .{});
    try api.mapMany(mapped.items);
    print("donesies\n", .{});

    for (mapped.items, segment_offsets.items, segment_sizes.items, 0..) |dst_range, offs, size, i| {
        print("mapping {d}\n", .{i});
        const dst: [*]u8 = @ptrFromInt(dst_range[0]);
        @memcpy(dst[0..size], test_exe[offs..][0..size]);
    }

    try api.spawn(
        mapped.items,
        segment_virt_addrs.items,
    );
    print("theoretically spawned\n", .{});
}

// FIXME: Bump allocate segment ranges and call proper map function
//
pub export fn entry() linksection(".entry") callconv(.c) noreturn {
    main() catch |e| {
        print("{t}\n", .{e});
    };
    while (true) {}
}

fn printError(e: anyerror) void {
    const name = @errorName(e);
    print("failed {*} {t}\n", .{name.ptr, e});
    //api.write(name);
}

pub fn main() !void {
    print("hello from bootstrap exectuable\n", .{});

    print("Getting meminfo\n", .{});
    var info = try api.getMeminfo();
    print("{any}\n", .{info});
    var ma = MapAlloc.init(&info);

    //var segment_sizes: [4]u32 = .{ 4096, 8192, 4096, 4096 };
    //var segment_ptrs: [4]u32 = undefined;
    //const ret = mapMany(&segment_sizes, &segment_ptrs);

    //print("{x} {any}\n", .{ret, segment_ptrs});

    //const a: []u8 = @as([*]u8, @ptrFromInt(segment_ptrs[3]))[0..segment_sizes[3]];
    //@memset(a, 0xff);
    //const p: *u32 = @ptrFromInt(segment_ptrs[0]);
    //p.* = 1;
    // REad exectuable
    //  * code segment
    //  * rodata
    //  * bss
    //  * data
    //
    loadProcess(&ma) catch |e| {
        print("hi mom\n", .{});
        printError(e);
        //api.write(name);
        //print("failed {*}\n", .{name.ptr});
    };

    print("hello world again\n", .{});
}

