const std = @import("std");

pub const Syscall = enum(u32) {
    write = 0,
    map_many = 1,
    get_meminfo = 2,
    spawn_process = 3,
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

pub fn errnoFromNum(err: i32) Errno {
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
    const res: i32 = @bitCast(syscall2(.map_many, @intFromPtr(ranges.ptr), @intCast(ranges.len)));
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

pub fn spawn(input_ranges: []const [2]u32, dest_addrs: []const u32) Errno!void {
    const res = syscall2(.spawn_process, @intFromPtr(input_ranges.ptr), @intFromPtr(dest_addrs.ptr));
    if (res < 0) return errnoFromNum(res);
}

fn syscall1(num: Syscall, arg0: u32) i32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> i32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
        : .{ .eax = true, .ebx = true, .ecx = true, .memory = true });
}

fn syscall2(num: Syscall, arg0: u32, arg1: u32) i32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> i32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
          [arg1] "{ecx}" (arg1)
        : .{ .eax = true, .ebx = true, .ecx = true, .memory = true });
}

fn syscall3(num: Syscall, arg0: u32, arg1: u32, arg2: u32) i32 {
    return asm volatile ("int $0x80"
        : [ret] "={eax}" (-> i32)
        : [num] "{eax}" (@intFromEnum(num)),
          [arg0] "{ebx}" (arg0),
          [arg1] "{ecx}" (arg1),
          [arg2] "{edx}" (arg2)
        : .{ .eax = true, .ebx = true, .ecx = true, .edx = true, .memory = true });
}

