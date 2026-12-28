const std = @import("std");

const load_addr = 0x1000;
const entry_addr = 0x2000;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();

    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 2) return error.InvalidArgs;

    const f = try std.Io.Dir.cwd().openFile(init.io, args[1], .{});
    defer f.close(init.io);

    var read_buf: [4096]u8 = undefined;
    var fr = f.reader(init.io, &read_buf);

    const header = try std.elf.Header.read(&fr.interface);

    if (header.entry != entry_addr) return error.Invalid;
    if (header.machine != .@"386") return error.Invalid;

    try validateProgramHeaders(&fr, header);
}

fn validateProgramHeaders(fr: *std.Io.File.Reader, header: std.elf.Header) !void {
    var it = header.iterateProgramHeaders(fr);

    while (try it.next()) |hdr| {
        if (hdr.p_type == std.elf.PT_DYNAMIC) return error.Invalid;
        if (hdr.p_type != std.elf.PT_LOAD) continue;
        if (hdr.p_vaddr != hdr.p_offset + load_addr) return error.Invalid;
    }
}
