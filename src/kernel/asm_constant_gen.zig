const std = @import("std");
const gdt = @import("gdt.zig");

const PageTable = @import("PageTable2.zig");

const phys_to_virt = 0xffffffff80000000;

// FIXME: Move to registers.zig or something
const CR4_32 = packed struct(u32) {
    vme: u1 = 0,
    pvi: u1 = 0,
    tsd: u1 = 0,
    de: u1 = 0,
    pse: u1 = 0,
    pae: u1 = 0,
    mce: u1 = 0,
    pge: u1 = 0,
    pce: u1 = 0,
    osfxsr: u1 = 0,
    osxmmexcpt: u1 = 0,
    umip: u1 = 0,
    la57: u1 = 0,
    vmxe: u1 = 0,
    smxe: u1 = 0,
    reserved1: u1 = 0,
    fsgsbase: u1 = 0,
    pcide: u1 = 0,
    osxsave: u1 = 0,
    reserved2: u1 = 0,
    smep: u1 = 0,
    smap: u1 = 0,
    pke: u1 = 0,
    cet: u1 = 0,
    pks: u1 = 0,
    reserved3: u7 = 0,
};

// FIXME: Move to registers.zig or something
const EFER = packed struct(u32) {
    syscall_enable: u1 = 0,
    reserved: u7 = 0,
    ia32_mode_enable: u1 = 0,
    reserved2: u1 = 0,
    ia32_mode_active: u1 = 0,
    execute_disable: u1 = 0,
    reserved3: u20 = 0,
};

// FIXME: Move to registers.zig or something
const CR0 = packed struct(u32) {
    pe: u1 = 0,
    mp: u1 = 0,
    em: u1 = 0,
    ts: u1 = 0,
    et: u1 = 0,
    ne: u1 = 0,
    reserved: u10 = 0,
    wp: u1 = 0,
    reserved2: u1 = 0,
    am: u1 = 0,
    reserved3: u10 = 0,
    nw: u1 = 0,
    cd: u1 = 0,
    pg: u1 = 0,
};


fn genVirtPdpt(w: *std.Io.Writer) !void {
    try w.print(
        \\.align 4096
        \\init_virt_pdpt:
        \\
    , .{});


    // Each PDPTE entry is responsible for 1G
    const idx = (phys_to_virt / 1024 / 1024 / 1024) & 0x1ff;

    if (idx > 0) {
        try w.print(
            \\    .rept {d}
            \\        .quad 0
            \\    .endr
            \\
        , .{idx});
    }

    try w.print("    .quad FIRST_G_PDPTE\n", .{});

    const remaining = 511 - idx;
    if (remaining > 0) {
        try w.print(
            \\    .rept {d}
            \\        .quad 0
            \\    .endr
            \\
        , .{remaining});
    }

    try w.print("\n", .{});
}

fn startEarlyDataSection(w: *std.Io.Writer) !void {
    try w.print(
        \\.pushsection .early_data,"aw"
        \\
    , .{});
}

fn endEarlyDataSection(w: *std.Io.Writer) !void {
    try w.print(
        \\.popsection
        \\
    , .{});
}

fn genPhysPdpt(w: *std.Io.Writer) !void {
    try w.print(
        \\.align 4096
        \\init_phys_pdpt:
        \\    .quad FIRST_G_PDPTE
        \\    .rept 511
        \\        .quad 0
        \\    .endr
        \\
        \\
    , .{});
}

fn genPml4(w: *std.Io.Writer, point_to_pdpte: u64) !void {

    // Each PML4 entry is responsible for 512G
    const virt_idx = (phys_to_virt / 1024 / 1024 / 1024 / 512) & 0x1ff;

    // This would require the init_phys and init_virt tables to be merged
    std.debug.assert(virt_idx != 0);

    // First G unconditionally identity mapped
    try w.print(
        \\.align 4096
        \\init_pml4:
        \\    .quad (init_phys_pdpt + 0x{x})
        \\
    , .{point_to_pdpte});


    if (virt_idx > 1) {
        try w.print(
            \\    .rept {d}
            \\        .quad 0
            \\    .endr
            \\
        , .{virt_idx - 1});
    }

    try w.print(
        \\    .quad (init_virt_pdpt + 0x{x})
        \\
    , .{point_to_pdpte});


    const remaining = 511 - virt_idx;
    if (remaining > 0) {
        try w.print(
            \\    .rept {d}
            \\        .quad 0
            \\    .endr
            \\
        , .{remaining});
    }
    try w.print("\n", .{});
}

fn genInitialCr4(w: *std.Io.Writer) !void {
    const init_cr4: u32 = @bitCast(CR4_32 {
        .pge = 1,
        .pae = 1,
    });

    try w.print(".equ INIT_CR4,0x{x}\n", .{init_cr4});
}

fn genIa32Enable(w: *std.Io.Writer) !void {
    const enable: u32 = @bitCast(EFER {
        .ia32_mode_enable = 1,
    });
    try w.print(".equ EFER_IA32_ENABLE,0x{x}\n", .{enable});
}

fn genCr0EnablePaging(w: *std.Io.Writer) !void {
    const enable: u32 = @bitCast(CR0 {
        .pg = 1,
    });
    try w.print(".equ CR0_PAGING_ENABLE,0x{x}\n", .{enable});
}

fn genGdt(w: *std.Io.Writer) !void {
    const code_segment: u64 = @bitCast(gdt.Entry.init(.{
        .base = 0,
        .limit = 0,
        .access = .{
            .p = 1,
            .e = 1,
            .rw = 1,
            .s = 1,
        },
        .flags = .{
            .l = 1,
        },
    }));

    const data_segment: u64 = @bitCast(gdt.Entry.init(.{
        .base = 0,
        .limit = 0,
        .access = .{
            .p = 1,
            .s = 1,
            .rw = 1,
        },
        .flags = .{},
    }));

    try w.print(
        \\gdt:
        \\    .quad 0
        \\    .quad 0x{x}
        \\    .quad 0x{x}
        \\.align 4
        \\    .word 0
        \\
        \\gdt_pointer:
        \\    .word . - gdt - 1
        \\    .long gdt
        \\
    , .{code_segment, data_segment});
}

pub fn main(init: std.process.Init) !void {
    const stdoutf = std.Io.File.stdout();
    var stdout_buf: [4096]u8 = undefined;

    var stdout_w = stdoutf.writer(init.io, &stdout_buf);

    const point_to_pdpte: u64 = @bitCast(PageTable.PML4E {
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
    });

    const first_g_mapping: u64 = @bitCast(PageTable.PML4E {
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
    });


    try stdout_w.interface.print(
        \\.equ FIRST_G_PDPTE, 0x{x}
        \\
    , .{first_g_mapping});

    try startEarlyDataSection(&stdout_w.interface);

    try genVirtPdpt(&stdout_w.interface);
    try genPhysPdpt(&stdout_w.interface);
    //genGdt();
    try genPml4(&stdout_w.interface, point_to_pdpte);
    try genInitialCr4(&stdout_w.interface);
    try genIa32Enable(&stdout_w.interface);
    try genCr0EnablePaging(&stdout_w.interface);
    try genGdt(&stdout_w.interface);

    try endEarlyDataSection(&stdout_w.interface);
    try stdout_w.flush();
}
