pub fn outb(port: u16, val: u8) void {
    // FIXME: Might want to force immediate port if port <= 255. Tried the
    // GCC-style combined "Nd" constraint for this; LLVM couldn't allocate a
    // register for it on this target (soft-float, restricted feature set),
    // so this stays on the always-dx form for now.
    asm volatile ("outb %[val], %[port]"
        :
        : [port] "{dx}" (port),
          [val] "{al}" (val),
        : .{ .memory = true });
}

pub fn inb(port: u16) u8 {
    // FIXME: Might want to force immediate port if port <= 255 - see outb.
    return asm volatile ("inb %[port], %[val]"
        : [val] "={al}" (-> u8),
        : [port] "{dx}" (port),
        : .{ .memory = true });
}
