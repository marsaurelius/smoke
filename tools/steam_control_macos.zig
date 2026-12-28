//! macOS-host implementations for steam_control: process discovery through libproc, mapped
//! libraries through `vmmap`. macOS has no `/proc`, so these stand in for the Linux paths.

const std = @import("std");
const Io = std.Io;

pub const Pid = std.posix.pid_t;

extern "c" fn proc_listallpids(buffer: ?*anyopaque, buffersize: c_int) c_int;
extern "c" fn proc_pidpath(pid: c_int, buffer: *anyopaque, buffersize: u32) c_int;

const max_path = 4096;

/// Every process whose executable path lies inside `game_dir`. macOS has no truncated-name
/// fallback like Linux's `comm`, because the full path is available.
pub fn gamePids(arena: std.mem.Allocator, game_dir: []const u8, _: []const []const u8) ![]Pid {
    var found: std.ArrayList(Pid) = .empty;
    for (try allPids(arena)) |pid| {
        const path = pidPath(arena, pid) orelse continue;
        if (path.len > game_dir.len and std.mem.startsWith(u8, path, game_dir) and path[game_dir.len] == '/') {
            try found.append(arena, pid);
        }
    }
    return found.toOwnedSlice(arena);
}

/// Whether any running process's executable is named `name` (basename match).
pub fn running(arena: std.mem.Allocator, name: []const u8) !bool {
    for (try allPids(arena)) |pid| {
        const path = pidPath(arena, pid) orelse continue;
        if (std.mem.eql(u8, std.Io.Dir.path.basename(path), name)) return true;
    }
    return false;
}

fn allPids(arena: std.mem.Allocator) ![]Pid {
    const needed = proc_listallpids(null, 0);
    if (needed <= 0) return &.{};
    const pids = try arena.alloc(c_int, @intCast(needed));
    const n = proc_listallpids(pids.ptr, @intCast(pids.len * @sizeOf(c_int)));
    if (n <= 0) return &.{};
    return pids[0..@intCast(@divFloor(n, @sizeOf(c_int)))];
}

fn pidPath(arena: std.mem.Allocator, pid: Pid) ?[]const u8 {
    if (pid == 0) return null;
    var buf: [max_path]u8 = undefined;
    const n = proc_pidpath(pid, &buf, buf.len);
    if (n <= 0) return null;
    return arena.dupe(u8, buf[0..@intCast(n)]) catch null;
}

/// The smoke/Steamworks/overlay libraries mapped into `pid`, read from `vmmap`. `vmmap` reads a
/// process of the same user without extra privilege.
pub fn mappedLibraries(arena: std.mem.Allocator, io: Io, pid: Pid) ![]const []const u8 {
    const result = std.process.run(arena, io, .{
        .argv = &.{ "/usr/bin/vmmap", "-w", try std.fmt.allocPrint(arena, "{d}", .{pid}) },
        .stdout_limit = .limited(64 * 1024 * 1024),
    }) catch return &.{};
    return librariesIn(arena, result.stdout);
}

fn librariesIn(arena: std.mem.Allocator, vmmap_out: []const u8) ![]const []const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, vmmap_out, '\n');
    while (lines.next()) |line| {
        // The path is the last field, an absolute path after whitespace. Earlier columns such
        // as the `r-x/r-x` protection also hold a `/`, so match ` /`, not the first `/`.
        const at = std.mem.indexOf(u8, line, " /") orelse continue;
        const path = std.mem.trimEnd(u8, line[at + 1 ..], " \t\r");
        const base = std.Io.Dir.path.basename(path);
        const wanted = for ([_][]const u8{ "smoke", "steam_api", "gameoverlay" }) |part| {
            if (std.ascii.findIgnoreCase(base, part) != null) break true;
        } else false;
        if (!wanted) continue;
        for (found.items) |f| {
            if (std.mem.eql(u8, f, path)) break;
        } else try found.append(arena, path);
    }
    return found.toOwnedSlice(arena);
}

test "librariesIn keeps the smoke and Steamworks libraries once each" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const out =
        "__TEXT  7f00000-7f10000 [  64K] r-x/r-x SM=COW  /Users/u/Game/libsmoke.dylib\n" ++
        "__DATA  7f10000-7f11000 [   4K] rw-/rw- SM=PRV  /Users/u/Game/libsmoke.dylib\n" ++
        "__TEXT  7f20000-7f30000 [  64K] r-x/r-x SM=COW  /Users/u/Game/Game.app/Contents/Frameworks/libsteam_api.dylib\n" ++
        "__TEXT  7f40000-7f50000 [  64K] r-x/r-x SM=COW  /usr/lib/libSystem.B.dylib\n";
    const libs = try librariesIn(arena.allocator(), out);
    try std.testing.expectEqual(@as(usize, 2), libs.len);
    try std.testing.expectEqualStrings("/Users/u/Game/libsmoke.dylib", libs[0]);
    try std.testing.expectEqualStrings("/Users/u/Game/Game.app/Contents/Frameworks/libsteam_api.dylib", libs[1]);
}
