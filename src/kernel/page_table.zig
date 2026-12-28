const std = @import("std");
const phys_alloc = @import("phys_alloc.zig");
const serial = @import("serial.zig");

pub const page_size_log2 = 12;

pub const PageDirectoryEntry = packed union(u32) {
    large: Large,
    small: Small,

    pub const not_present: PageDirectoryEntry = @bitCast(@as(u32, 0));

    fn isLarge(self: PageDirectoryEntry) bool {
        // small and large have an overlapping p value so this is safe
        return (self.large.p == 1);
    }

    pub const Large = packed struct(u32) {
        p: u1,
        rw: u1,
        us: u1,
        pwt: u1,
        pcd: u1,
        a: u1,
        d: u1,
        ps: u1,
        g: u1,
        avl: u3,
        pat: u1,
        addr_high: u8,
        rsvd: u1,
        addr_low: u10,
    };

    pub const Small = packed struct(u32) {
        p: u1,
        rw: u1,
        us: u1,
        pwt: u1,
        pcd: u1,
        a: u1,
        avl2: u1,
        ps: u1,
        avl1: u4,
        addr: u20,
    };
};

extern var PHYS_TO_VIRT: u8;
extern var _kernel_start_virt: u8;
extern var _kernel_end_virt: u8;

pub inline fn physToVirtOffset() u32 {
    return @intFromPtr(&PHYS_TO_VIRT);
}

pub inline fn kernelStartVirt() u32 {
    return @intFromPtr(&_kernel_start_virt);
}

pub inline fn kernelEndVirt() u32 {
    return @intFromPtr(&_kernel_end_virt);
}

pub const PageTableEntry = packed struct(u32) {
    p: u1,
    rw: u1,
    us: u1,
    pwt: u1,
    pcd: u1,
    a: u1,
    d: u1,
    pat: u1,
    g: u1,
    avl: u3,
    addr: u20,
};

pub const PageTable = [1024]PageTableEntry;

const page_size = phys_alloc.page_size;

pub const PageFlags = struct {
    write: bool = false,
    user: bool = false,
};

pub const PageDirectory = struct {
    entries: [1024]PageDirectoryEntry align(4096) = undefined,

    const chunk_size = 4 * 1024 * 1024;

    pub fn initFrom(self: *PageDirectory, other: *PageDirectory) void {
        std.debug.assert(physToVirtOffset() % chunk_size == 0);

        const first_entry = kernelStartVirt() / chunk_size;
        const last_entry = std.mem.alignForward(u32, kernelEndVirt(), chunk_size) / chunk_size;

        @memset(&self.entries, .not_present);

        for (first_entry..last_entry) |i| {
            self.entries[i] = other.entries[i];
        }
    }

    pub fn unmap4M(self: *PageDirectory, virt_start: u32, virt_end: u32) void {
        const aligned_start = std.mem.alignForward(u32, virt_start, chunk_size);
        const aligned_end = std.mem.alignBackward(u32, virt_end, chunk_size);
        if (aligned_end <= aligned_start) return;

        var chunk = aligned_start / chunk_size;
        const last_chunk = aligned_end / chunk_size;
        while (chunk < last_chunk) : (chunk += 1) {
            self.entries[chunk] = .not_present;
        }

        reloadCr3();
    }

    pub fn mapRange(self: *PageDirectory, virt_start: u32, virt_end_unaligned: u32, flags: PageFlags) !void {
        std.debug.assert(virt_start % page_size == 0);

        const virt_end = (virt_end_unaligned + page_size - 1) / page_size * page_size;
        std.debug.assert(virt_end % page_size == 0);

        var virt = virt_start;
        while (virt < virt_end) : (virt += page_size) {
            serial.print("{d} {d}\n", .{virt, virt_end});
            const phys = try phys_alloc.allocPage();
            try self.mapPage(virt, phys, flags);

            const page: *[page_size]u8 = @ptrFromInt(virt);
            @memset(page, 0);
        }
        serial.print("all done\n", .{});
    }

    pub fn mapPage(self: *PageDirectory, virt: u32, phys: u32, flags: PageFlags) !void {
        const pd_idx = virt >> 22;
        const pt_idx = (virt >> 12) & 0x3ff;

        const pt = try self.getOrCreatePageTable(pd_idx);
        pt[pt_idx] = .{
            .p = 1,
            .rw = @intFromBool(flags.write),
            .us = @intFromBool(flags.user),
            .pwt = 0,
            .pcd = 0,
            .a = 0,
            .d = 0,
            .pat = 0,
            .g = 0,
            .avl = 0,
            .addr = @intCast(phys >> 12),
        };
    }

    pub fn setupRecursive(self: *PageDirectory) void {
        const dir_phys: u32 = @intFromPtr(&self.entries) - physToVirtOffset();
        self.entries[recursive_pd_idx] = .{ .small = .{
            .p = 1,
            .rw = 1,
            .us = 0,
            .pwt = 0,
            .pcd = 0,
            .a = 0,
            .avl2 = 0,
            .ps = 0,
            .avl1 = 0,
            .addr = @intCast(dir_phys >> 12),
        } };
        reloadCr3();
    }

    fn getOrCreatePageTable(self: *PageDirectory, pd_idx: u32) !*PageTable {
        std.debug.assert(pd_idx != recursive_pd_idx);

        const existing = self.entries[pd_idx];

        if (existing.small.p == 1 and existing.small.ps == 0) {
            return ptVirtAddr(pd_idx);
        }

        const table_phys = try phys_alloc.allocPage();

        self.entries[pd_idx] = .{ .small = .{
            .p = 1,
            .rw = 1,
            .us = 1,
            .pwt = 0,
            .pcd = 0,
            .a = 0,
            .avl2 = 0,
            .ps = 0,
            .avl1 = 0,
            .addr = @intCast(table_phys >> 12),
        } };

        reloadCr3();

        const pt = ptVirtAddr(pd_idx);

        if (existing.isLarge()) {
            expandLargePDE(existing.large, pt);
        } else {
            @memset(pt, @bitCast(@as(u32, 0)));
        }

        return pt;
    }
};

fn expandLargePDE(large: PageDirectoryEntry.Large, pt: *PageTable) void {
    const base_phys: u32 = @as(u32, large.addr_low) << 22;
    for (pt, 0..) |*entry, j| {
        entry.* = .{
            .p = 1,
            .rw = large.rw,
            .us = large.us,
            .pwt = 0,
            .pcd = 0,
            .a = 0,
            .d = 0,
            .pat = 0,
            .g = 0,
            .avl = 0,
            .addr = @intCast((base_phys + j * page_size) >> 12),
        };
    }
}

pub const recursive_pd_idx: u32 = 1023;

fn ptVirtAddr(pd_idx: u32) *PageTable {
    // https://wiki.osdev.org/User:Neon/Recursive_Paging
    //
    // This is something I would never think of myself, but the PDE and PTE entries
    // follow a similar enough shape that if you treat your page directory as a
    // page table, the second layer resolution that the MMU does ends up pointing
    // to the page tables themselves. So we take the last 4M of memory space and
    // that basically ends up being an array of page table entries :O
    //
    // Note that this will do something insane if there isn't an entry already
    // in place, and will do something VERY insane if there is a large entry
    // there
    const table_window_base: u32 = recursive_pd_idx * PageDirectory.chunk_size;
    return @ptrFromInt(table_window_base + pd_idx * page_size);
}

fn reloadCr3() void {
    asm volatile (
        \\mov %cr3, %eax
        \\mov %eax, %cr3
        :
        :
        : .{ .eax = true, .memory = true });
}
