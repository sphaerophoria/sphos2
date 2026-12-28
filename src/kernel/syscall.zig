const std = @import("std");
const serial = @import("serial.zig");
const page_table = @import("page_table.zig");
const processes = @import("processes.zig");
const api = @import("api.zig");

pub export fn isr() callconv(.naked) void {
    asm volatile (
        \\push %ecx
        \\push %ebx
        \\push %eax
        \\call dispatch
        \\add $12, %esp
        \\iret
    );
}

export fn dispatch(num: u32, arg0: u32, arg1: u32, arg2: u32) callconv(.c) u32 {
    return dispatchInner(num, arg0, arg1, arg2) catch |e| return @bitCast(api.errnoToNum(e));
}

fn dispatchInner(num: u32, arg0: u32, arg1: u32, arg2: u32) api.Errno!u31 {
    _ = arg2;
    const n = std.enums.fromInt(api.Syscall, num) orelse return error.InvalidSyscall;

    const current_pid = 0;

    switch (n) {
        .write => {
            const ptr: [*]const u8 = @ptrFromInt(arg0);
            serial.writeAll(ptr[0..arg1]);
            return std.math.cast(u31, arg1) orelse return error.InvalidArg;
        },
        .get_meminfo => {
            const meminfo_unsafe = PtrArg.init(arg0);

            const segments = processes.process_table.get(current_pid).mapped_segments.items();
            const meminfo = meminfo_unsafe.toPtr(api.Meminfo, segments) orelse return error.InvalidArg;

            var i: usize = 0;

            meminfo.* = .{
                .mapped_regions = undefined,
                .max_addr = page_table.physToVirtOffset(),
                .page_size_log2 = page_table.page_size_log2,
            };

            while (i < segments.len) {
                meminfo.mapped_regions[i] = .{ segments[i].start, segments[i].end };
                i += 1;
            }

            while (i < meminfo.mapped_regions.len) {
                meminfo.mapped_regions[i] = .{ 0, 0 };
                i += 1;
            }

            return 0;
        },
    }
}

const PtrArg = struct {
    val: u32,

    fn init(val: u32) PtrArg {
        return .{ .val = val };
    }

    fn toPtr(self: PtrArg, comptime T: type, segments: []processes.VirtualRegion) ?*T {
        if (!ptrIsMapped(segments, self.val, @sizeOf(T))) return null;
        return @ptrFromInt(self.val);
    }
};

fn ptrIsMapped(segments: []processes.VirtualRegion, ptr: u32, len_bytes: usize) bool {
    const end = std.math.add(u32, ptr, len_bytes) catch return false;
    for (segments) |s| {
        if (s.fullyContains(.init(ptr, end))) {
            return true;
        }
    }
    return false;
}
