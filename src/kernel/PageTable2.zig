const std = @import("std");


// Note PS is not allowed to be used
pub const PML4E = PDPTE;
pub const PDPTE = packed struct(u64) {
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

