const std = @import("std");

const PageAllocator = @This();

const Batch = [8]u64; // lol 1 cache line
const batch_size_bits = 512;

// FIXME: Level1 may be better as just []u64
level1: []Batch,
level2: []Batch,

// Contiguous search might just be a simd pattern match on level2 just straight raw

const page_size = 4096;

// Mark each page in entire memory range as single bit in level2
// If bit is set it is in use
//
//  Each bit in level1 corresponds to 512 bits in level2 because that == 1 cache line
//
// physical range -> simd scan level2
pub fn init(alloc: std.mem.Allocator, size: usize) !PageAllocator {
    std.debug.assert(size % page_size == 0);

    // 512 pages == 512 bits (im not stupid i swear)
    // 512 * 4096;
    const level2 = try alloc.allocWithOptions(Batch, (size / page_size + 511) / 512, .fromByteUnits(512), null);
    const level1 = try alloc.allocWithOptions(Batch, (level2.len + 511) / 512, .fromByteUnits(512), null);
    @memset(std.mem.sliceAsBytes(level2), 0);
    @memset(std.mem.sliceAsBytes(level1), 0);

    // FIXME: Overflow needs to be set initially
    // memory size is 100 pages -> 512 pages
    //for (size_in_pages..num_pages_tracked) self.markAllocated();

    // FIXME: Mark these pages as allocated at some point
    return .{
        .level1 = level1,
        .level2 = level2,
    };
}

// Go through multiboot rangas, kernel bss, text, rodata etc.
pub fn markAllocated(self: PageAllocator, page_idx: usize) void {
    const level2_idx = BatchIdx.calc(page_idx);

    // FIXME: This feels like the abstraction is wrong
    self.level2[level2_idx.outer][level2_idx.inner] |= @as(u64, 1) << level2_idx.offs;

    const batch_is_fully_allocated = blk: for (self.level2[level2_idx.outer]) |v| {
        if (v != std.math.maxInt(u64)) {
            break :blk false;
        }
    } else true;

    if (batch_is_fully_allocated) {
        const level1_idx = BatchIdx.calc(level2_idx.outer);
        self.level1[level1_idx.outer][level1_idx.inner] |= @as(u64, 1) << level1_idx.offs;
    }
}

fn scanBatchFreeIdx(batch: Batch) ?usize {
    for (batch, 0..) |v, sub_idx| {
        // FIXME double check that this is necessary
        if (v == std.math.maxInt(u64)) continue;

        // FIXME kinda implies that we should invert our representation
        // (look into what this compiles to)
        const offs = @ctz(~v);

        return sub_idx * 64 + offs;
    }

    return null;
}

fn scanFreeIdx(elems: []Batch) ?usize {
    for (elems, 0..) |batch, batch_idx| {
        if (scanBatchFreeIdx(batch)) |batch_offs| return batch_idx * 512 + batch_offs;
    }

    return null;
}

pub fn allocPageIdx(self: PageAllocator) !usize {
    const level2_idx = scanFreeIdx(self.level1) orelse return error.OutOfMemory;
    const page_idx = level2_idx * 512 + (scanBatchFreeIdx(self.level2[level2_idx]) orelse unreachable);
    // FIXME: Maybe we are double doing some math, but fuck it idc
    self.markAllocated(page_idx);
    return page_idx;
}

pub fn freePageIdx(self: PageAllocator, page_idx: usize) void {
    const level2_idx = BatchIdx.calc(page_idx);
    self.level2[level2_idx.outer][level2_idx.inner] &= ~(@as(u64, 1) << level2_idx.offs);

    const level1_idx = BatchIdx.calc(level2_idx.outer);
    self.level1[level1_idx.outer][level1_idx.inner] &= ~(@as(u64, 1) << level1_idx.offs);
}

test "page allocator sizing" {
    var alloc_buf: [1 * 1024 * 1024]u8 = undefined;

    {
        var alloc = std.heap.FixedBufferAllocator.init(&alloc_buf);
        const pa = try PageAllocator.init(alloc.allocator(), page_size);
        try std.testing.expectEqual(1, pa.level2.len);
        try std.testing.expectEqual(1, pa.level1.len);
    }

    {
        var alloc = std.heap.FixedBufferAllocator.init(&alloc_buf);
        const pa = try PageAllocator.init(alloc.allocator(), page_size * 512 * 4);
        try std.testing.expectEqual(4, pa.level2.len);
        try std.testing.expectEqual(1, pa.level1.len);
    }

    {
        var alloc = std.heap.FixedBufferAllocator.init(&alloc_buf);
        const pa = try PageAllocator.init(alloc.allocator(), page_size * 512 * 512 * 4);
        try std.testing.expectEqual(512 * 4, pa.level2.len);
        try std.testing.expectEqual(4, pa.level1.len);
    }
}

test "TMP worst case timing" {
    var alloc_buf: [6 * 1024 * 1024]u8 = undefined;
    var io = std.Io.Threaded.init_single_threaded;

    {
        var alloc = std.heap.FixedBufferAllocator.init(&alloc_buf);
        const pa = try PageAllocator.init(alloc.allocator(), 128 * 1024 * 1024 * 1024);
        @memset(&alloc_buf, 0xff); // mark all elements in pa as allocated

        _ = pa.freePageIdx(128 * 1024 * 1024 * 1024 / 4096 - 1);

        const start = std.Io.Clock.Timestamp.now(io.io(), .boot);
        const page_idx = try pa.allocPageIdx();
        const end = std.Io.Clock.Timestamp.now(io.io(), .boot);
        std.debug.print("{d} {f}\n", .{page_idx, start.durationTo(end).raw});

    }
}

test "page allocator sanity" {
    var alloc_buf: [1 * 1024 * 1024]u8 = undefined;

    {
        var alloc = std.heap.FixedBufferAllocator.init(&alloc_buf);
        const pa = try PageAllocator.init(alloc.allocator(), page_size * 512 * 512 * 4);

        for (0..511) |idx| {
            pa.markAllocated(idx);
        }

        // Every entry in level1 to be 0
        // 1 entry in level2 to be 1
        for (pa.level1) |l1b| {
            for (l1b) |v| {
                try std.testing.expectEqual(0, v);
            }
        }

        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][0]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][1]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][2]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][3]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][4]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][5]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][6]);
        try std.testing.expectEqual(0x7fffffffffffffff, pa.level2[0][7]);
        for (pa.level2[1..]) |l2b| {
            for (l2b) |v| {
                try std.testing.expectEqual(0, v);
            }
        }

        pa.markAllocated(511);

        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][0]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][1]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][2]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][3]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][4]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][5]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][6]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][7]);
        for (pa.level2[1..]) |l2b| {
            for (l2b) |v| {
                try std.testing.expectEqual(0, v);
            }
        }
        try std.testing.expectEqual(1, pa.level1[0][0]);
        try std.testing.expectEqual(0, pa.level1[0][1]);
        try std.testing.expectEqual(0, pa.level1[0][2]);
        try std.testing.expectEqual(0, pa.level1[0][3]);
        try std.testing.expectEqual(0, pa.level1[0][4]);
        try std.testing.expectEqual(0, pa.level1[0][5]);
        try std.testing.expectEqual(0, pa.level1[0][6]);
        try std.testing.expectEqual(0, pa.level1[0][7]);

        for (pa.level1[1..]) |l1b| {
            for (l1b) |v| {
                try std.testing.expectEqual(0, v);
            }
        }

        pa.freePageIdx(7);
        try std.testing.expectEqual(0, pa.level1[0][0]);
        try std.testing.expectEqual(0, pa.level1[0][1]);
        try std.testing.expectEqual(0, pa.level1[0][2]);
        try std.testing.expectEqual(0, pa.level1[0][3]);
        try std.testing.expectEqual(0, pa.level1[0][4]);
        try std.testing.expectEqual(0, pa.level1[0][5]);
        try std.testing.expectEqual(0, pa.level1[0][6]);
        try std.testing.expectEqual(0, pa.level1[0][7]);

        try std.testing.expectEqual(0xffffffffffffff7f, pa.level2[0][0]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][1]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][2]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][3]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][4]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][5]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][6]);
        try std.testing.expectEqual(std.math.maxInt(u64), pa.level2[0][7]);

        try std.testing.expectEqual(7, try pa.allocPageIdx());
        try std.testing.expectEqual(512, try pa.allocPageIdx());
    }
}

const BatchIdx = struct {
    outer: usize,
    inner: usize,
    offs: u6,

    fn calc(page_idx: usize)  BatchIdx {
        const outer = page_idx / batch_size_bits; // -> 1
        const inner = (page_idx % batch_size_bits) / 64; // 2 ;
        const offs: u6 = @intCast(page_idx % 64);

        return .{
            .outer = outer,
            .inner = inner,
            .offs = offs,
        };
    }

};

test "batch idx calculation" {
    // 512 + 64 * 2  + 5
    // outer idx 1
    // inner idx 2
    // offs 5

    // second batch (idx 1)
    // 3rd u64 in that batch (idx 2)
    // 6th bit in that u64 (idx 5)
    const idx = BatchIdx.calc(512 + 64 * 2 + 5);
    try std.testing.expectEqual(1, idx.outer);
    try std.testing.expectEqual(2, idx.inner);
    try std.testing.expectEqual(5, idx.offs);
}

//pub fn allocPage(self: PageAllocator) [*]u8 {
//    // load 512 byte segment as several u64s
//    // @clz on each element here
//}

