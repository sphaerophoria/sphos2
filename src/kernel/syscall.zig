const std = @import("std");
const serial = @import("serial.zig");
const page_table = @import("page_table.zig");
const processes = @import("processes.zig");
const api = @import("api.zig");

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
        .map_many => {
            serial.print("in map many\n", .{});
            const ranges_unsafe = PtrArg.init(arg0);
            const num_ranges = arg1;

            const process = processes.process_table.get(current_pid);
            const mp = &process.mapped_segments;
            const segments = mp.items();

            const ranges = ranges_unsafe.toSlice([2]u32, segments, num_ranges) orelse {
                serial.print("Invalid ranges\n", .{});
                return error.InvalidArg;
            };

            const initial_len = segments.len;
            errdefer mp.shrink(initial_len);

            // FIXME: errdefer free all ranges from page table

            serial.print("looping ranges\n", .{});

            for (0..num_ranges) |i| {
                serial.print("looping ranges {d}\n", .{i});
                // FIXME: We need to pre-check that all ranges are page aligned
                const start = ranges[i][0];
                const end = ranges[i][1];
                // FIXME: Round up end to page size
                try mp.append(.{ .start = start, .end = end });
                serial.print("mapping\n", .{});
                process.page_directory.mapRange(start, end, .{ .user = true, .write = true }) catch |e| {
                    serial.print("ruh roh\n", .{});
                    return e;
                };
                serial.print("Mapped range {x} {x}\n", .{start, end});
            }

            serial.print("bye bye\n", .{});
            return 0;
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
        .spawn_process => {
            //serial.print("Time to spawn :)\n", .{});

            // FIXME: Consider making get failable
            //const current_process = processes.process_table.get(current_pid);
            //const new_process = try processes.process_table.create();

            //new_process.page_directory.initFrom(&current_process.page_directory);
            // Allocate new process stuff
            //   * Kernel stack
            //   * page directory
            // Create a new virtual memory space
            //   * Copy kernel mappings
            // Take virtual memory mappings and apply them to new virtual memory space
            return error.Unimplemented;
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

    fn toSlice(self: PtrArg, comptime T: type, segments: []processes.VirtualRegion, size: usize) ?[]T {
        if (size > std.math.maxInt(usize) / @sizeOf(T)) return null;
        if (!ptrIsMapped(segments, self.val, @sizeOf(T) * size)) return null;
        const p: [*]T =  @ptrFromInt(self.val);
        return p[0..size];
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
