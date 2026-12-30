
pub const Entry = packed struct(u64) {
    limit: u16,
    base: u24,
    access_byte: u8,
    limit2: u4,
    flags: u4,
    base2: u8,

    pub const Init = struct {
        limit: u20,
        base: u32,
        access: Access,
        flags: Flags,
    };

    pub const Access = packed struct(u8) {
        a: u1 = 0,
        rw: u1 = 0,
        dc: u1 = 0,
        e: u1 = 0,
        s: u1 = 0,
        dpl: u2 = 0,
        p: u1 = 0,
    };

    pub const Flags = packed struct(u4) {
        reserved: u1 = 0,
        l: u1 = 0,
        db: u1 = 0,
        g: u1 = 0,
    };

    pub fn init(args: Init) Entry {
        return .{
            .limit = @truncate(args.limit),
            .limit2 = @truncate(args.limit >> 16),
            .base = @truncate(args.base),
            .base2 = @truncate(args.base >> 24),
            .access_byte = @bitCast(args.access),
            .flags = @bitCast(args.flags),
        };
    }
};
