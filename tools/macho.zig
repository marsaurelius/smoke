//! Reading just enough of a Mach-O header to tell which CPUs a library or executable holds.
//! macOS ships one file for several CPUs (a "fat" or universal binary), so a single library
//! can serve a native arm64 game and an x86_64 game that runs under Rosetta.

const std = @import("std");

/// The CPUs an image holds code for.
pub const Archs = struct {
    x86_64: bool = false,
    arm64: bool = false,

    /// Whether the image runs on both an Apple Silicon and an Intel Mac.
    pub fn universal(self: Archs) bool {
        return self.x86_64 and self.arm64;
    }
};

const mh_magic_64: u32 = 0xfeedfacf;
const fat_magic: u32 = 0xcafebabe;
const fat_magic_64: u32 = 0xcafebabf;
const cpu_type_x86_64: u32 = 0x01000007;
const cpu_type_arm64: u32 = 0x0100000c;

/// A real universal binary holds a handful of slices; this bounds a corrupt count.
const max_fat_archs = 8;

/// The CPUs a Mach-O image holds code for, read from its leading bytes. Null when the bytes are
/// not a 64-bit Mach-O image or a fat file of them. A 32-bit slice is ignored: every Mac that
/// still runs Steam has dropped 32-bit code.
pub fn archs(header: []const u8) ?Archs {
    if (header.len < 8) return null;

    // A thin image: the magic and CPU type are little-endian, as written by the CPU.
    if (std.mem.readInt(u32, header[0..4], .little) == mh_magic_64) {
        return fromCpuType(std.mem.readInt(u32, header[4..8], .little));
    }

    // A fat file: the header is always big-endian, followed by one record per slice.
    const magic = std.mem.readInt(u32, header[0..4], .big);
    const record_size: usize = switch (magic) {
        fat_magic => 20,
        fat_magic_64 => 32,
        else => return null,
    };
    const count = std.mem.readInt(u32, header[4..8], .big);
    if (count == 0 or count > max_fat_archs) return null;

    var found: Archs = .{};
    for (0..count) |i| {
        const at = 8 + i * record_size;
        if (header.len < at + 4) break;
        const slice = fromCpuType(std.mem.readInt(u32, header[at..][0..4], .big)) orelse continue;
        found.x86_64 = found.x86_64 or slice.x86_64;
        found.arm64 = found.arm64 or slice.arm64;
    }
    if (!found.x86_64 and !found.arm64) return null;
    return found;
}

fn fromCpuType(cpu: u32) ?Archs {
    return switch (cpu) {
        cpu_type_x86_64 => .{ .x86_64 = true },
        cpu_type_arm64 => .{ .arm64 = true },
        else => null,
    };
}

// ─── tests ──────────────────────────────────────────────────────────────────

fn thin(cpu: u32) [8]u8 {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u32, buf[0..4], mh_magic_64, .little);
    std.mem.writeInt(u32, buf[4..8], cpu, .little);
    return buf;
}

fn fat(magic: u32, cpus: []const u32) [8 + 4 * 32]u8 {
    var buf: [8 + 4 * 32]u8 = @splat(0);
    std.mem.writeInt(u32, buf[0..4], magic, .big);
    std.mem.writeInt(u32, buf[4..8], @intCast(cpus.len), .big);
    const record: usize = if (magic == fat_magic_64) 32 else 20;
    for (cpus, 0..) |cpu, i| std.mem.writeInt(u32, buf[8 + i * record ..][0..4], cpu, .big);
    return buf;
}

test "a thin image reports its one CPU" {
    const arm = thin(cpu_type_arm64);
    try std.testing.expectEqual(Archs{ .arm64 = true }, archs(&arm).?);
    const intel = thin(cpu_type_x86_64);
    try std.testing.expectEqual(Archs{ .x86_64 = true }, archs(&intel).?);
    try std.testing.expect(!archs(&arm).?.universal());
}

test "a fat file reports every 64-bit slice, in either record size" {
    for ([_]u32{ fat_magic, fat_magic_64 }) |magic| {
        const both = fat(magic, &.{ cpu_type_x86_64, cpu_type_arm64 });
        try std.testing.expect(archs(&both).?.universal());
        const arm_only = fat(magic, &.{cpu_type_arm64});
        try std.testing.expectEqual(Archs{ .arm64 = true }, archs(&arm_only).?);
    }
}

test "a 32-bit slice does not count, and a file with none is not recognized" {
    const cpu_type_i386: u32 = 7;
    const mixed = fat(fat_magic, &.{ cpu_type_i386, cpu_type_x86_64 });
    try std.testing.expectEqual(Archs{ .x86_64 = true }, archs(&mixed).?);
    const only_i386 = fat(fat_magic, &.{cpu_type_i386});
    try std.testing.expectEqual(@as(?Archs, null), archs(&only_i386));
}

test "other formats, truncated headers, and absurd slice counts are rejected" {
    try std.testing.expectEqual(@as(?Archs, null), archs(""));
    try std.testing.expectEqual(@as(?Archs, null), archs("\x7fELF\x02\x01\x01\x00"));
    try std.testing.expectEqual(@as(?Archs, null), archs("MZ\x90\x00\x03\x00\x00\x00"));
    var many = fat(fat_magic, &.{cpu_type_arm64});
    std.mem.writeInt(u32, many[4..8], 0xffff, .big);
    try std.testing.expectEqual(@as(?Archs, null), archs(&many));
    var none = fat(fat_magic, &.{});
    try std.testing.expectEqual(@as(?Archs, null), archs(&none));
}
