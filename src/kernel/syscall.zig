const std = @import("std");
const serial = @import("serial.zig");
const page_table = @import("page_table.zig");
const processes = @import("processes.zig");

const Number = enum(u32) {
    write = 0,
    map_many = 1,
};

const Errno = error {
    InvalidArg,
    InvalidSyscall,
    OutOfMemory,
};

fn errnoToNum(err: Errno) i32 {
    switch (err) {
        Errno.InvalidArg => return -1,
        Errno.InvalidSyscall => return -2,
        Errno.OutOfMemory => return -3,
    }
}

pub export fn isr() callconv(.naked) void {
    asm volatile (
        \\push %edx
        \\push %ecx
        \\push %ebx
        \\push %eax
        \\call dispatch
        \\add $16, %esp
        \\iret
    );
}

export fn dispatch(num: u32, arg0: u32, arg1: u32, arg2: u32) callconv(.c) u32 {
    return dispatchInner(num, arg0, arg1, arg2) catch |e| return @bitCast(errnoToNum(e));
}

fn dispatchInner(num: u32, arg0: u32, arg1: u32, arg2: u32) Errno!u31 {
    const n = std.enums.fromInt(Number, num) orelse return error.InvalidSyscall;

    switch (n) {
        .write => {
            const ptr: [*]const u8 = @ptrFromInt(arg0);
            serial.writeAll(ptr[0..arg1]);
            return std.math.cast(u31, arg1) orelse return error.InvalidArg;
        },
        .map_many => {
            const sizes: [*]const u32 = @ptrFromInt(arg0);
            const ptrs: [*]u32 = @ptrFromInt(arg1);
            const len = arg2;

            if (!ptrIsUs(sizes, len)) {
                serial.print("Invalid size array\n", .{});
                return error.InvalidArg;
            }
            if (!ptrIsUs(ptrs, len)) {
                serial.print("Invalid ptrs array\n", .{});
                return error.InvalidArg;
            }

            // Allocate len * size virtual memory addresses
            // Allocate backing physical pages
            var alloc = processes.process_table[0].us_vm_alloc.asAlloc();

            // FIXME: If we had a free API we should free on failure

            for (sizes[0..len], ptrs[0..len]) |in, *out| {
                out.* = alloc.alloc(in) catch |e| {
                    serial.print("Alloc failure\n", .{});
                    return e;
                };
                try page_table.page_directory.mapRange(out.*, out.* + in, .{ .user = true, .write = true });
            }

            return 0;
        },
    }
}

fn ptrIsUs(ptr: anytype, len: usize) bool {
    const ptr_u32: u32 = @intFromPtr(ptr);
    return ptr_u32 + len <= page_table.physToVirtOffset();
}

const error_return: u32 = @bitCast(@as(i32, -1));
