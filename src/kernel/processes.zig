const std = @import("std");
const sphtud = @import("sphtud");
const BuddyAlloc = @import("BuddyAlloc.zig");
const page_table = @import("page_table.zig");

pub var process_table: ProcessTable = undefined;

const ProcessTable = struct {
    processes_buf: Pool.Buffers(16),
    processes: sphtud.util.ObjectPoolLinear(Process),

    const Pool = sphtud.util.ObjectPoolLinear(Process);

    pub fn initPinned(self: *ProcessTable) void {
        self.processes = self.processes_buf.makePool();
        self.processes.available.markAllocated(0);
    }

    pub fn create(self: *ProcessTable) !*Process {
        return (try self.processes.acquire()).val;
    }

    pub fn get(self: *ProcessTable, pid: u32) *Process {
        return self.processes.get(pid);
    }
};

pub const VirtualRegion = struct {
    start: u32,
    end: u32, // exclusive

    const empty: VirtualRegion = .{ .start = 0, .end = 0 };

    pub fn init(start: u32, end: u32) VirtualRegion {
        const end_aligned = std.mem.alignForward(u32, end, 1 << page_table.page_size_log2);
        return .{ .start = start, .end = end_aligned };
    }

    pub fn isEmpty(self: VirtualRegion) bool {
        return self.start == self.end;
    }

    pub fn fullyContains(self: VirtualRegion, other: VirtualRegion) bool {
        return self.start <= other.start and self.end >= other.end;
    }

    pub fn overlaps(self: VirtualRegion, other: VirtualRegion) bool {
        const no_overlap = other.end <= self.start  or self.end <= other.start;
        return !no_overlap;
    }
};

test "VirtualRegion overlaps" {
    try std.testing.expectEqual(true, VirtualRegion.init(0, 50).overlaps(.init(25, 75)));
    try std.testing.expectEqual(true, VirtualRegion.init(25, 75).overlaps(.init(0, 50)));
    try std.testing.expectEqual(true, VirtualRegion.init(25, 75).overlaps(.init(20, 80)));
    try std.testing.expectEqual(true, VirtualRegion.init(20, 80).overlaps(.init(25, 75)));
    try std.testing.expectEqual(false, VirtualRegion.init(0, 20).overlaps(.init(20, 40)));
}

const MappedSegments = struct {
    inner: [16]VirtualRegion,

    pub fn items(self: *MappedSegments) []VirtualRegion {
        return self.inner[0..self.len()];
    }

    pub fn append(self: *MappedSegments, region: VirtualRegion) !void {
        const segments = self.items();
        if (segments.len == self.inner.len) return error.OutOfMemory;
        for (segments) |s| {
            if (s.overlaps(region)) return error.InvalidArg;
        }

        self.inner[segments.len] = region;
    }

    pub fn shrink(self: *MappedSegments, new_len: usize) void {
        for (new_len..self.inner.len) |i| {
            if (self.inner[i].isEmpty()) break;
            self.inner[i] = .empty;
        }
    }

    fn len(self: *const MappedSegments) usize {
        for (&self.inner, 0..) |v, i| {
            if (v.isEmpty()) return i;
        }

        return self.inner.len;
    }
};

pub const Process = struct {
    page_directory: page_table.PageDirectory,
    mapped_segments: MappedSegments,

    pub fn mapRange(self: *Process, range: VirtualRegion, flags: page_table.PageFlags) !void {
        try self.page_directory.mapRange(range.start, range.end, flags);
        self.mapped_segments.append(range) catch unreachable;
    }
};

