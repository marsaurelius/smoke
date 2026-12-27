//! macOS interception: real functions standing in for the `steam_api` exports that hand the game
//! its Steam interfaces. Each calls the genuine export, then swaps the vtable entries of the
//! interface it returned (see `client.onInterfaceCreated`). Anything the game later reaches
//! through a hooked `ISteamClient` accessor is hooked there.
//!
//! Emitted only on macOS and never for the test binary. On Linux and Windows the same job is
//! done by one inline detour on steamclient's `CreateInterface`.

const builtin = @import("builtin");
const std = @import("std");

const client = @import("client.zig");
const interfaces = @import("interfaces.zig");
const logger = @import("pouch").logger;
const proxy_exports = @import("../proxy_exports.zig");

const HSteamUser = c_int;

const CreateFn = *const fn (?[*:0]const u8) callconv(.c) ?*anyopaque;
const FindFn = *const fn (HSteamUser, ?[*:0]const u8) callconv(.c) ?*anyopaque;
const ClientFn = *const fn () callconv(.c) ?*anyopaque;

fn missing(comptime name: []const u8) noreturn {
    logger.err("{s} was called, but the original library is not loaded or does not export it", .{ .src = @src(), .args = .{name} });
    std.process.abort();
}

fn target(comptime name: []const u8) *anyopaque {
    return proxy_exports.originalAddress(name) orelse missing(name);
}

fn createInterface(version: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const orig: CreateFn = @ptrCast(@alignCast(target("SteamInternal_CreateInterface")));
    const result = orig(version);
    if (version) |v| client.onInterfaceCreated(std.mem.span(v), result);
    return result;
}

fn findOrCreateUserInterface(user: HSteamUser, version: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const orig: FindFn = @ptrCast(@alignCast(target("SteamInternal_FindOrCreateUserInterface")));
    const result = orig(user, version);
    if (version) |v| client.onInterfaceCreated(std.mem.span(v), result);
    return result;
}

fn findOrCreateGameServerInterface(user: HSteamUser, version: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    const orig: FindFn = @ptrCast(@alignCast(target("SteamInternal_FindOrCreateGameServerInterface")));
    const result = orig(user, version);
    if (version) |v| client.onInterfaceCreated(std.mem.span(v), result);
    return result;
}

/// `SteamClient()`: the version is not passed, so hook it as the ISteamClient family (the
/// fallback lookup table covers the accessors).
fn steamClient() callconv(.c) ?*anyopaque {
    const orig: ClientFn = @ptrCast(@alignCast(target("SteamClient")));
    const result = orig();
    client.onInterfaceCreated(interfaces.steam_client, result);
    return result;
}

/// One wrapper per flat accessor: call the genuine `SteamAPI_Steam<Kind>_v<NNN>()`, then hook
/// the interface it returned as the version its name stands for.
fn FlatWrapper(comptime name: []const u8, comptime version: []const u8) type {
    return struct {
        fn call() callconv(.c) ?*anyopaque {
            const orig: ClientFn = @ptrCast(@alignCast(target(name)));
            const result = orig();
            client.onInterfaceCreated(version, result);
            return result;
        }
    };
}

comptime {
    if (builtin.target.os.tag == .macos and !builtin.is_test) {
        @setEvalBranchQuota(2_000_000);
        for (proxy_exports.names) |name| {
            if (proxy_exports.flatInterfaceVersion(name)) |version| {
                @export(&FlatWrapper(name, version).call, .{ .name = name, .linkage = .strong });
            }
        }
        @export(&createInterface, .{ .name = "SteamInternal_CreateInterface", .linkage = .strong });
        @export(&findOrCreateUserInterface, .{ .name = "SteamInternal_FindOrCreateUserInterface", .linkage = .strong });
        @export(&findOrCreateGameServerInterface, .{ .name = "SteamInternal_FindOrCreateGameServerInterface", .linkage = .strong });
        @export(&steamClient, .{ .name = "SteamClient", .linkage = .strong });
    }
}
