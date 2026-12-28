const std = @import("std");

// Flat array where each level doubles in size
// so if we mark level indices the data looks like
// 1122333344444444 ...
data: []u32,
level_lens: []u32,
first_level_log2: u5,

const BuddyAlloc = @This();

pub fn Buffers(comptime max_alloc: usize, comptime min_alloc: usize) type {
    const max_alloc_log2 = std.math.log2(max_alloc);
    const min_alloc_log2 = std.math.log2(min_alloc);
    const first_level_log2 = max_alloc_log2 - 1;
    const levels = first_level_log2 - min_alloc_log2 + 1;

    return struct {
        buf: [levelOffset(levels)]u32,
        lens: [levels]u32,

        pub fn initPinned(self: *@This()) void {
            self.buf[0] = 0;
            self.lens = @splat(0);
            self.lens[0] = 1;
            var ret = BuddyAlloc{
                .data = &self.buf,
                .level_lens = &self.lens,
                .first_level_log2 = first_level_log2,
            };
            const first = ret.alloc(min_alloc) catch unreachable;
            std.debug.assert(first == 0);
            ret.level(0).push(1 << first_level_log2) catch unreachable;
        }

        pub fn asAlloc(self: *@This()) BuddyAlloc {
            return BuddyAlloc{
                .data = &self.buf,
                .level_lens = &self.lens,
                .first_level_log2 = first_level_log2,
            };
        }
    };
}

pub fn alloc(self: BuddyAlloc, size: u32) !u32 {
    const num_levels: u5 = @intCast(self.level_lens.len);
    const desired_level = allocSizeToLevel(self.first_level_log2, num_levels, size) orelse return error.OutOfMemory;
    const fetched_ptr, const fetched_level = try self.popSmallestMatchingPtr(desired_level);
    try self.splitAndPushPtr(fetched_ptr, fetched_level, desired_level);
    return fetched_ptr;
}

fn popSmallestMatchingPtr(self: BuddyAlloc, desired_level: u5) !struct { u32, u5 } {
    var fetched_level = desired_level;
    const fetched_ptr = blk: while (true) {
        if (self.level(fetched_level).pop()) |p| break :blk p;
        if (fetched_level == 0) return error.OutOfMemory;
        fetched_level -= 1;
    };
    return .{ fetched_ptr, fetched_level };
}

fn splitAndPushPtr(self: BuddyAlloc, fetched_ptr: u32, fetched_level: u5, desired_level: u5) !void {
    var cur_level = fetched_level;
    while (cur_level < desired_level) {
        const fetched_size = @as(u32, 1) << @intCast(self.first_level_log2 - cur_level);
        cur_level += 1;
        // This should be impossible, the arrays are sized such that the
        // capacity of each level is double the previous level. That being
        // said, crashing the kernel is pretty bad. Split the difference,
        // return an error, but don't do any cleanup and lose some memory
        self.level(cur_level).push(fetched_ptr + fetched_size / 2) catch return error.Internal;
    }
}

const Level = struct {
    elems: []u32,
    len: *u32,

    fn push(self: Level, elem: u32) !void {
        if (self.len.* >= self.elems.len) return error.OutOfMemory;
        self.elems[self.len.*] = elem;
        self.len.* += 1;
    }

    fn pop(self: Level) ?u32 {
        if (self.len.* == 0) return null;
        self.len.* -= 1;
        return self.elems[self.len.*];
    }
};

fn level(self: BuddyAlloc, level_idx: u5) Level {
    const start = levelOffset(level_idx);
    const end = levelOffset(level_idx + 1);

    return .{
        .elems = self.data[start..end],
        .len = &self.level_lens[level_idx],
    };
}

test "allocation" {

    var buffers: BuddyAlloc.Buffers(1 * 1024 * 1024, 8 * 1024) = undefined;
    buffers.initPinned();
    // 512K, 256K, 128K, 64K, 32K, 16K, 8K
    const ba = buffers.asAlloc();

    try std.testing.expectEqual(7, ba.level_lens.len);
    try std.testing.expectEqualSlices( u32, &.{
        1, 1, 1, 1, 1, 1, 1
    }, ba.level_lens, // second 512K still available
    );

    _ = try ba.alloc(512 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 1, 1, 1, 1, 1, 1
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 1, 1, 1, 1, 1, 0
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 1, 1, 1, 1, 0, 1
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);
    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 1, 1, 1, 0, 1, 1
        }, ba.level_lens,
    );
}

fn allocSizeToLevel(first_level_log2: u5, num_levels: u5, size: u32) ?u5 {
    if (size == 0) return null;
    // size == 1 is a special case, as log2(size - 1) is undefined
    const size_l2 = if (size == 1) 0 else std.math.log2(size - 1) + 1;
    if (size_l2 > first_level_log2) return null;
    const level_idx = std.math.cast(u5, first_level_log2 - size_l2) orelse return null;
    // Round small allocations up to the smallest level we actually have
    return @min(level_idx, num_levels - 1);
}

test "allocSizeToLevel" {
    const first_level = std.math.log2(2 * 1024 * 1024 * 1024);
    const num_levels = 20; // 2G down to 4K, inclusive
    try std.testing.expectEqual(0, allocSizeToLevel(first_level, num_levels, 2 * 1024 * 1024 * 1024));
    try std.testing.expectEqual(1, allocSizeToLevel(first_level, num_levels, 1 * 1024 * 1024 * 1024));
    try std.testing.expectEqual(2, allocSizeToLevel(first_level, num_levels, 512 * 1024 * 1024));
    try std.testing.expectEqual(1, allocSizeToLevel(first_level, num_levels, 512 * 1024 * 1024 + 1));
    // Smallest representable level is 4K, at index 19
    try std.testing.expectEqual(19, allocSizeToLevel(first_level, num_levels, 4 * 1024));
    // Anything smaller than the smallest level rounds up to it
    try std.testing.expectEqual(19, allocSizeToLevel(first_level, num_levels, 2 * 1024));
    try std.testing.expectEqual(19, allocSizeToLevel(first_level, num_levels, 1));
}

fn levelOffset(level_idx: u5) u32 {
    return calcBufSize(level_idx + 1) - 1;
}

fn calcBufSize(levels: u5) u32 {
    return (@as(u32, 1) << (levels)) - 1;
}

test "calcBufSize" {
    try std.testing.expectEqual(0, calcBufSize(0));
    try std.testing.expectEqual(1, calcBufSize(1));
    try std.testing.expectEqual(3, calcBufSize(2));
    try std.testing.expectEqual(7, calcBufSize(3));
}
