const std = @import("std");

pub const Syscall = enum(u32) {
    write = 0,
    get_meminfo = 1,
    map_many = 2,
};

pub const Meminfo = extern struct {
    mapped_regions: [16][2]u32,
    max_addr: u32,
    page_size_log2: u8
};

pub const Errno = error {
    InvalidArg,
    InvalidSyscall,
    OutOfMemory,
    Internal,
    Unimplemented,
};

pub fn errnoToNum(err: Errno) i32 {
    switch (err) {
        Errno.InvalidArg => return -1,
        Errno.InvalidSyscall => return -2,
        Errno.OutOfMemory => return -3,
        Errno.Internal => return -4,
        Errno.Unimplemented => return -5,
    }
}

pub fn errnoFromNum(err: isize) Errno {
    return switch (err) {
        -1 => Errno.InvalidArg,
        -2 => Errno.InvalidSyscall,
        -3 => Errno.OutOfMemory,
        -4 => Errno.Internal,
        -5 => Errno.Unimplemented,
        else => unreachable,
    };
}

pub fn write(buf: []const u8) void {
    _ = syscall2(.write, @intFromPtr(buf.ptr), buf.len);
}

pub fn mapMany(ranges: [][2]u32) Errno!void {
    const res: isize = @bitCast(syscall2(.map_many, @intFromPtr(ranges.ptr), @intCast(ranges.len)));
    if (res < 0) {
        return errnoFromNum(res);
    }
}

pub fn getMeminfo() Errno!Meminfo {
    var ret: Meminfo = undefined;
    const res = syscall1(.get_meminfo, @intFromPtr(&ret));
    if (res < 0) return errnoFromNum(res);
    return ret;
}

fn syscall1(num: Syscall, arg0: usize) isize {
    return asm volatile ("int $0x80"
        : [ret] "={rax}" (-> isize)
        : [num] "{rax}" (@intFromEnum(num)),
          [arg0] "{rbx}" (arg0),
        : .{ .rax = true, .rbx = true, .rcx = true, .memory = true });
}

fn syscall2(num: Syscall, arg0: usize, arg1: usize) isize {
    return asm volatile ("int $0x80"
        : [ret] "={rax}" (-> isize)
        : [num] "{rax}" (@intFromEnum(num)),
          [arg0] "{rbx}" (arg0),
          [arg1] "{rcx}" (arg1)
        : .{ .rax = true, .rbx = true, .rcx = true, .memory = true });
}

