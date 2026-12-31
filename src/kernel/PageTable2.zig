const std = @import("std");
const processes = @import("processes.zig");

const PageTable = @This();

pml4: [512]PML4E,

pub fn initPinned(self: *PageTable) void {
    @memset(&self.pml4, .empty);
}

fn index(self: *PageTable, phys_base: usize, pml4_idx: usize, pdpt_idx: usize, pd_idx: usize, pt_idx: usize) PTE {
    const pdpt: [*]PDPTE = @ptrFromInt(self.pml4[pml4_idx].getAddr(phys_base));
    const pd: [*]PDE = @ptrFromInt(pdpt[pdpt_idx].getAddr(phys_base));
    const pt: [*]PTE = @ptrFromInt(pd[pd_idx].getAddr(phys_base));
    return pt[pt_idx];
}

pub const Mapper = struct {
    parent: *PageTable,
    // FIXME: only need range.end
    range: processes.VirtualRegion,
    cursor: usize,
    buffered_phys: usize,
    phys_base: usize,

    // One level is a PTE which is different >:(
    // buf[0] == PML4E
    // buf[1] == PDPTE
    // buf[2] == PDE
    // buf[3] == PTE
    // FIXME: Exploiting fact that PTE and PDE are close enough to treat them
    // the same here, but that's fucked
    table_buf: [4]*PDE,
    table_pos: u8,

    const Action = enum {
        feed_page,
        finished,
    };

    pub fn next(self: *Mapper) !Action {

        while (true) {
            // Trying to get to 4th level :)
            if (self.table_pos == 0) {
                self.table_buf[0] = &self.parent.pml4[nextTableIdx(self.cursor, 3)];
                self.table_pos += 1;
            }

            while (self.table_pos < 4) {
                const parent = self.table_buf[self.table_pos - 1];

                if (parent.p == 0) {
                    if (self.buffered_phys == 0) return .feed_page;

                    try parent.setPhysAddr(self.buffered_phys);
                    // FIXME: Set other flags
                    parent.p = 1;
                    self.buffered_phys = 0;
                }

                // We need a fucking PDE
                const next_table: [*]PDE = @ptrFromInt(parent.getAddr(self.phys_base));
                const idx = nextTableIdx(self.cursor, 3 - self.table_pos);
                self.table_buf[self.table_pos] = &next_table[idx];
                self.table_pos += 1;
            }

            if (self.buffered_phys == 0) {
                return .feed_page;
            }

            // FIXME: Jesus christ
            const pte: *PTE = @ptrFromInt(@as(usize, @intFromPtr(self.table_buf[3])));
            try pte.setPhysAddr(self.buffered_phys);
            // FIXME: Set other flags
            pte.p = 1;
            self.buffered_phys = 0;


            std.debug.print("Advancing cursor\n", .{});
            // Advance cursor
            self.cursor += 4096;
            self.table_pos = 3;

            if (self.cursor >= self.range.end) return .finished;

            // FIXME: There's probably some way to clean up the below
            if (self.cursor % (4096 * 512) == 0) {
                self.table_pos = 2;
            }

            if (self.cursor % (4096 * 512 * 512) == 0) {
                self.table_pos = 1;
            }

            if (self.cursor % (4096 * 512 * 512 * 512) == 0) {
                self.table_pos = 0;
            }
        }
    }

    fn nextTableIdx(addr: u64, layer: u8) usize {
        const shift: u6 = @intCast(layer * 9 + 12);
        const ret = (addr >> shift) & 0x1ff;
        return ret;
    }

    pub fn feed(self: *Mapper, page_phys: usize) void {
        const page: [*]align(4096) u8 = @ptrFromInt(self.phys_base + page_phys);
        // This does the right thing for a PDE/PTE AND new page :)
        @memset(page[0..4096], 0);
        self.buffered_phys = page_phys;
    }
};

pub fn mapRegion(pt: *PageTable, r: processes.VirtualRegion, phys_base: u64) Mapper {
    // If this fails, you'd want to release every single physical page that
    // wasn't allocated before
    return .{
        .table_pos = 0,
        .table_buf = undefined,
        .phys_base = phys_base,
        .parent = pt,
        .cursor = r.start,
        .buffered_phys = 0,
        .range = r,
    };
}

test "single page" {
    var pt: PageTable = undefined;
    pt.initPinned();

    var mapper = pt.mapRegion(.init(4096, 8192), 0);

    var buf: [1 * 1024 * 1024]u8 = undefined;
    var alloc = std.heap.FixedBufferAllocator.init(&buf);

    var pages_fed: usize = 0;
    while (true) switch (try mapper.next()) {
        .feed_page => {
            const phys = try alloc.allocator().allocWithOptions(u8, 4096, .fromByteUnits(4096), null);
            mapper.feed(@intFromPtr(phys.ptr));
            pages_fed += 1;
        },
        .finished => break,
    };

    const pml4e = pt.pml4[0];
    const pdpt: [*]PDE = @ptrFromInt(pml4e.getAddr(0));
    const pdpte = pdpt[0];
    const pd: [*]PDE = @ptrFromInt(pdpte.getAddr(0));
    const pde = pd[0];
    const pt2: [*]PTE = @ptrFromInt(pde.getAddr(0));
    try std.testing.expectEqual(pt2[1].p, 1);
    try std.testing.expectEqual(pt2[1].getAddr(0), @as(usize, @intFromPtr(alloc.buffer.ptr)) + alloc.end_index - 4096);
    // PML4 already there
    // 1 PDPTE
    // 1 PDE
    // 1 PTE
    // 1 Page
    try std.testing.expectEqual(4, pages_fed);
}


test "3 pages" {
    var pt: PageTable = undefined;
    pt.initPinned();

    var mapper = pt.mapRegion(.init(1 * 1024 * 1024 * 1024 + 4096, 1 * 1024 * 1024 * 1024 + 4096 * 4), 0);

    var buf: [1 * 1024 * 1024]u8 = undefined;
    var alloc = std.heap.FixedBufferAllocator.init(&buf);

    var pages_fed: usize = 0;
    while (true) switch (try mapper.next()) {
        .feed_page => {
            const phys = try alloc.allocator().allocWithOptions(u8, 4096, .fromByteUnits(4096), null);
            mapper.feed(@intFromPtr(phys.ptr));
            pages_fed += 1;
        },
        .finished => break,
    };

    const pml4e = pt.pml4[0];
    const pdpt: [*]PDE = @ptrFromInt(pml4e.getAddr(0));
    const pdpte = pdpt[1];
    const pd: [*]PDE = @ptrFromInt(pdpte.getAddr(0));
    const pde = pd[0];
    const pt2: [*]PTE = @ptrFromInt(pde.getAddr(0));
    try std.testing.expectEqual(pt2[1].p, 1);
    try std.testing.expectEqual(pt2[2].p, 1);
    try std.testing.expectEqual(pt2[3].p, 1);
    try std.testing.expectEqual(6, pages_fed);
}

test "3 pages crossing PDPT boundary" {
    var pt: PageTable = undefined;
    pt.initPinned();

    var mapper = pt.mapRegion(.init(1 * 1024 * 1024 * 1024 - 4096, 1 * 1024 * 1024 * 1024 + 4096 * 2), 0);

    var buf: [1 * 1024 * 1024]u8 = undefined;
    var alloc = std.heap.FixedBufferAllocator.init(&buf);

    var pages_fed: usize = 0;
    while (true) switch (try mapper.next()) {
        .feed_page => {
            const phys = try alloc.allocator().allocWithOptions(u8, 4096, .fromByteUnits(4096), null);
            mapper.feed(@intFromPtr(phys.ptr));
            pages_fed += 1;
        },
        .finished => break,
    };

    try std.testing.expectEqual(1, pt.index(0, 0, 0, 511, 511).p);
    try std.testing.expectEqual(1, pt.index(0, 0, 1, 0, 0).p);
    try std.testing.expectEqual(1, pt.index(0, 0, 1, 0, 1).p);
    // Count the unique numbers above... 8
    try std.testing.expectEqual(8, pages_fed);
}



// Note PS is not allowed to be used
pub const PML4E = PDE;
pub const PDPTE = PDE;

// Entry resembles an address with the low bits used for metadata
pub const PDE = packed struct(u64) {
    p: u1,
    rw: u1,
    us: u1,
    pwt: u1,
    pcd: u1,
    a: u1,
    avl1: u1,
    ps: u1,
    avl2: u4,
    addr: u40,
    avl3: u11,
    xd: u1,

    const empty: PDPTE = @bitCast(@as(u64, 0));

    fn getAddr(self: PDE, phys_base: u64) u64 {
        return (@as(u64, self.addr) << 12) + phys_base;
    }

    fn setPhysAddr(self: *PDE, addr: u64) !void {
        if (addr >= 1 << 48) return error.OutOfMemory;
        if (addr % 4096 != 0) return error.Invalid;

        self.addr = @intCast(addr >> 12);
    }
};

pub const PTE = packed struct(u64) {
    p: u1,
    rw: u1,
    us: u1,
    pwt: u1,
    pcd: u1,
    a: u1,
    d: u1,
    pat: u1,
    g: u1,
    avl1: u3,
    addr: u40,
    avl2: u7,
    pk: u4,
    xd: u1,

    const empty: PDPTE = @bitCast(@as(u64, 0));

    // FIXME: Duped getAddr/setPhysAddr
    fn getAddr(self: PTE, phys_base: u64) u64 {
        return (@as(u64, self.addr) << 12) + phys_base;
    }

    fn setPhysAddr(self: *PTE, addr: u64) !void {
        if (addr >= 1 << 48) return error.OutOfMemory;
        if (addr % 4096 != 0) return error.Invalid;

        self.addr = @intCast(addr >> 12);
    }
};



pub fn main() !void {
    const point_to_pdpte = PML4E {
        .avl1 = 0,
        .avl2 = 0,
        .avl3 = 0,
        .p = 1,
        .rw = 1,
        .us = 0,
        .pwt = 0,
        .pcd = 0,
        .a = 0,
        .ps = 0,
        .addr = 0, // to be filled in by asm
        .xd = 0,
    };

    const first_g_mapping = PDPTE {
        .avl1 = 0,
        .avl2 = 0,
        .avl3 = 0,
        .p = 1,
        .rw = 1,
        .us = 0,
        .pwt = 0,
        .pcd = 0,
        .a = 0,
        .ps = 1,
        .addr = 0,
        .xd = 0,
    };

    //const empty = PDPTE {
    //    .avl1 = 0,
    //    .avl2 = 0,
    //    .avl3 = 0,
    //    .p = 0,
    //    .rw = 0,
    //    .us = 0,
    //    .pwt = 0,
    //    .pcd = 0,
    //    .a = 0,
    //    .ps = 0,
    //    .addr = 0,
    //    .xd = 1,
    //};

    std.debug.print("0x{x}\n", .{@as(u64, @bitCast(point_to_pdpte))});
    std.debug.print("0x{x}\n", .{@as(u64, @bitCast(first_g_mapping))});
}

