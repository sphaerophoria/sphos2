const std = @import("std");
const sphtud = @import("sphtud");
const multiboot = @import("multiboot.zig");
const page_table = @import("page_table.zig");

pub const page_size = 4096;

pub const FrameAlloc = sphtud.util.IndexAlloc(3);

pub var frame_alloc: FrameAlloc = undefined;

pub fn init(ram: multiboot.Extent) !multiboot.Extent {
    const top = std.mem.alignBackward(u32, ram.end, page_size);
    const num_pages = top / page_size;

    const mem: [*]u8 = @ptrFromInt(page_table.physToVirtOffset() + ram.start);
    var buf_alloc = sphtud.alloc.BufAllocator.init(mem[0 .. top - ram.start]);

    frame_alloc = try FrameAlloc.initAllocFull(buf_alloc.backAllocator(), num_pages);

    return .{ .start = ram.start + buf_alloc.back_idx, .end = top };
}

pub fn allocPage() !u32 {
    const frame = try frame_alloc.alloc();
    return @intCast(frame * page_size);
}

pub fn markRange(extent: multiboot.Extent) void {
    const first = extent.start / page_size;
    const last = (extent.end + page_size - 1) / page_size;
    for (first..last) |frame| {
        frame_alloc.markAllocated(frame);
    }
}

pub fn markAvailable(extent: multiboot.Extent) void {
    const first = extent.start / page_size;
    const last = (extent.end + page_size - 1) / page_size;
    for (first..last) |frame| {
        frame_alloc.freeIdx(frame);
    }
}
