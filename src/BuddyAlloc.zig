const std = @import("std");

// 2G of memory space (kinda)
// Min size is 4k
//
// 4k == 2^12
// 2G == 2^31
// level 0 implicit
// level 1 1 1G
// level 2 2 512M
// level 3 4 256M
// level 4 8 256M
//levels: [8]

// 1
// 2 ^ 2== 4 - 2 2

data: []u32,
level_lens: []u32,
first_level_log2: u5,

const BuddyAlloc = @This();

pub fn Buffers(comptime max_alloc: usize, comptime min_alloc: usize) type {
    const max_alloc_log2 = std.math.log2(max_alloc);
    const min_alloc_log2 = std.math.log2(min_alloc);
    const levels = max_alloc_log2 - min_alloc_log2 + 1;

    return struct {
        buf: [calcBufSize(levels)]u32,
        lens: [levels]u32,

        pub fn initPinned(self: *@This()) void {
            self.buf[0] = 0; // Initial pointer
            self.lens = @splat(0);
            self.lens[0] = 1;
            var ret = BuddyAlloc{
                .data = &self.buf,
                .level_lens = &self.lens,
                .first_level_log2 = max_alloc_log2,
            };
            const first = ret.alloc(min_alloc) catch unreachable;
            std.debug.assert(first == 0);
        }

        pub fn asAlloc(self: *@This()) BuddyAlloc {
            return BuddyAlloc{
                .data = &self.buf,
                .level_lens = &self.lens,
                .first_level_log2 = max_alloc_log2,
            };
        }
    };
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

pub fn alloc(self: BuddyAlloc, size: u32) !u32 {
    const desired_level = allocSizeToLevel(self.first_level_log2, size) orelse return error.OutOfMemory;
    var fetched_level = desired_level;

    const fetched_ptr = blk: while (true) {
        if (self.level(fetched_level).pop()) |p| break :blk p;
        if (fetched_level == 0) return error.OutOfMemory;
        fetched_level -= 1;
    };

    // fetched level <= desired_level
    while (fetched_level < desired_level) {
        const fetched_size = @as(u32, 1) << @intCast(self.first_level_log2 - fetched_level);
        fetched_level += 1;
        // FIXME: Maybe crashing here is fucking stupid and dumb and stupid and dumb
        self.level(fetched_level).push(fetched_ptr + fetched_size / 2) catch unreachable;
    }

    return fetched_ptr;
}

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
    // 1M, 512K, 256K, 128K, 64K, 32K, 16K, 8K
    const ba = buffers.asAlloc();

    try std.testing.expectEqual(8, ba.level_lens.len);
    // FIXME: Discard first level
    try std.testing.expectEqualSlices( u32, &.{
        0, 1, 1, 1, 1, 1, 1, 1
    }, ba.level_lens, // 1M buffer gone, 1 512K available
    );

    _ = try ba.alloc(512 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 0, 1, 1, 1, 1, 1, 1
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 0, 1, 1, 1, 1, 1, 0
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 0, 1, 1, 1, 1, 0, 1
        }, ba.level_lens,
    );

    _ = try ba.alloc(8 * 1024);
    _ = try ba.alloc(8 * 1024);

    try std.testing.expectEqualSlices( u32, &.{
            0, 0, 1, 1, 1, 0, 1, 0
        }, ba.level_lens,
    );
}

fn allocSizeToLevel(first_level_log2: u5, size: u32) ?u5 {
    // FIXME: maybe small allcoations should round up
    if (size == 0) return null;
    const size_l2 = std.math.log2(size - 1) + 1;
    if (size_l2 > first_level_log2) return null;
    return std.math.cast(u5, first_level_log2 - size_l2);
}

test "allocSizeToLevel" {
    const first_level = std.math.log2(2 * 1024 * 1024 * 1024);
    try std.testing.expectEqual(0, allocSizeToLevel(first_level, 2 * 1024 * 1024 * 1024));
    try std.testing.expectEqual(1, allocSizeToLevel(first_level, 1 * 1024 * 1024 * 1024));
    try std.testing.expectEqual(2, allocSizeToLevel(first_level, 512 * 1024 * 1024));
    try std.testing.expectEqual(1, allocSizeToLevel(first_level, 512 * 1024 * 1024 + 1));
}

fn levelOffset(level_idx: u5) u32 {
    return calcBufSize(level_idx);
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
