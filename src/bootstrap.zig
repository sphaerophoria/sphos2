const std = @import("std");

const Syscall = enum(u32) {
    write = 0,
    map_many = 1,
};

fn syscall(num: Syscall, arg0: u32, arg1: u32) u32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> u32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
          [arg1] "{ecx}" (arg1)
        : .{ .eax = true, .ebx = true, .ecx = true, .memory = true });
}

fn syscall3(num: Syscall, arg0: u32, arg1: u32, arg2: u32) u32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> u32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
          [arg1] "{ecx}" (arg1),
          [arg2] "{edx}" (arg2)
        : .{ .eax = true, .ebx = true, .ecx = true, .edx = true, .memory = true });
}

fn mapMany(sizes: []u32, ptrs: []u32) u32 {
    std.debug.assert(sizes.len == ptrs.len);
    return syscall3(.map_many, @intFromPtr(sizes.ptr), @intFromPtr(ptrs.ptr), @intCast(sizes.len));
}

fn print(comptime fmt: []const u8, args: anytype) void {
    var buf: [4096]u8 = undefined;
    const to_write = std.fmt.bufPrint(&buf, fmt, args) catch &buf;
    _ = syscall(.write, @intFromPtr(to_write.ptr), to_write.len);
}

const test_exe = @embedFile("bootstrap/bootstrap_loader");

fn loadProcess() !void {
    var reader = std.Io.Reader.fixed(test_exe);
    const hdr = try std.elf.Header.read(&reader);
    var it = hdr.iterateSectionHeadersBuffer(test_exe);
    var segment_sizes_buf: [16]u32 = undefined;
    var segment_offsets_buf: [16]u32 = undefined;
    var segment_ptrs: [16]u32 = undefined;
    var segment_sizes = std.ArrayList(u32).initBuffer(&segment_sizes_buf);
    var segment_offsets = std.ArrayList(u32).initBuffer(&segment_offsets_buf);
    while (try it.next()) |sh| {
        if (sh.sh_addr != 0) {
            print("addr 0x{x} offs 0x{x} size 0x{x}\n", .{sh.sh_addr, sh.sh_offset, sh.sh_size});
            try segment_sizes.appendBounded(@intCast(sh.sh_size));
            try segment_offsets.appendBounded(@intCast(sh.sh_offset));
        }
    }

    const ret: i32 = @bitCast(mapMany(segment_sizes.items, segment_ptrs[0..segment_sizes.items.len]));
    if (ret < 0) return error.MapFailed;
    for (segment_ptrs[0..segment_sizes.items.len], segment_sizes.items, segment_offsets.items, 0..) |dst_u32, size, offs, i| {
        const dst: [*]u8 = @ptrFromInt(dst_u32);
        @memcpy(dst[0..size], test_exe[offs..][0..size]);
        if (i == 2) break;
    }

    print("{x}\n", .{@as([*]u8, @ptrFromInt(segment_ptrs[3]))[0..10]});
    // on load test_exe is at u8@c27dd4
    // FIXME: 0x38890 is the offset of the ibnary int he executable, not the offset of the xe
    const test_exe2: [*]u8 = @ptrFromInt(0xc60654);
    print("elf header {any}\n", .{test_exe2[0..10]});
    print("should be code {any}\n", .{test_exe[0x38890..][0..10]});

}

pub export fn entry() linksection(".entry") callconv(.c) noreturn {
    print("hello from bootstrap exectuable\n", .{});
    print("{x}\n", .{test_exe[0x38890..][0..10]});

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
    loadProcess() catch |e| {
        print("failed {t}\n", .{e});
    };

    print("hello world again\n", .{});
    while (true) {}
}
