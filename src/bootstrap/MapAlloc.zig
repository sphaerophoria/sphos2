const std = @import("std");
const api = @import("../kernel/api.zig");

end: u32,
cursor: u32,
page_size_log2: u5,

const MapAlloc = @This();

pub fn init(meminfo: *api.Meminfo) MapAlloc {
    // FIXME: claude impled and I don't like it
    const num_regions = blk: for (meminfo.mapped_regions, 0..) |r, i| {
        if (r[0] == r[1]) break :blk i;
    } else meminfo.mapped_regions.len;

    const regions = meminfo.mapped_regions[0..num_regions];
    std.mem.sort([2]u32, regions, {}, regionLessThan);

    const largest_hole = findLargestHole(regions, @as(u32, 1) << @intCast(meminfo.page_size_log2), meminfo.max_addr);

    return .{
        .end = largest_hole[1],
        .cursor = largest_hole[0],
        .page_size_log2 = @intCast(meminfo.page_size_log2),
    };
}

pub fn allocRange(self: *MapAlloc, size: u32) ![2]u32 {
    var rounded = size + (@as(u32, 1) << self.page_size_log2) - 1;
    rounded >>= self.page_size_log2;
    rounded <<= self.page_size_log2;
    if (self.cursor + rounded > self.end) return error.OutOfMemory;

    defer self.cursor += rounded;
    return .{self.cursor, self.cursor + rounded };
}

pub fn checkpoint(self: *const MapAlloc) u32 {
    return self.cursor;
}

pub fn restore(self: *MapAlloc, cp: u32) void {
    self.cursor = cp;
}

fn regionLessThan(_: void, a: [2]u32, b: [2]u32) bool {
    return a[0] < b[0];
}

fn findLargestHole(regions: []const [2]u32, min: u32, max: u32) [2]u32 {
    if (regions.len == 0) return .{ min, min };
    std.debug.assert(std.sort.isSorted([2]u32, regions, {}, regionLessThan));

    var largest_hole: struct {
        start: u32 = 0,
        end: u32 = 0,
        size: u32 = 0,

        fn update(self: *@This(), start: u32, end: u32) void {
            const new_size = end - start;
            if (new_size <= self.size) return;
            self.start = start;
            self.end = end;
            self.size = new_size;
        }
    } = .{};

    largest_hole.update(min, regions[0][0]);
    for (0..regions.len -| 1) |i| {
        largest_hole.update(regions[i][1], regions[i + 1][0]);
    }
    largest_hole.update(regions[regions.len -| 1][1], max);
    return .{largest_hole.start, largest_hole.end};
}

test "largest hole finding" {
    try std.testing.expectEqualSlices(u32, &.{5, 30}, &findLargestHole(&.{
        .{ 30, 35 },
        .{ 50, 100 },
    }, 5, 120));

    try std.testing.expectEqualSlices(u32, &.{100, 140}, &findLargestHole(&.{
        .{ 30, 35 },
        .{ 50, 100 },
    }, 5, 140));

    try std.testing.expectEqualSlices(u32, &.{0, 30}, &findLargestHole(&.{
        .{ 30, 35 },
        .{ 50, 100 },
    }, 0, 110));
}
