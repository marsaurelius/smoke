//! macOS loader entry: Mach-O `__mod_init_func` / `__mod_term_func` slots that dyld calls when
//! the dylib is mapped and unmapped, the Mach-O equivalent of ELF `.init_array` / `.fini_array`
//! (proxy mode, or a `DYLD_INSERT_LIBRARIES` hook-mode injection).

const smoke = @import("smoke.zig");

fn onLoad() callconv(.c) void {
    // dyld passes no module handle to an initializer. Any code address inside this image
    // identifies it to pouch's loader queries (`dladdr` resolves the image from an address it
    // covers), so pass our own function pointer as the self handle.
    smoke.init(@ptrCast(@constCast(&onLoad)));
}

fn onUnload() callconv(.c) void {
    smoke.shutdown();
}

// One pointer-sized slot each. Hidden visibility keeps them out of the dynamic symbol table,
// which should carry the steam_api surface and nothing else.
const smoke_mod_init_entry: *const fn () callconv(.c) void linksection("__DATA,__mod_init_func") = &onLoad;
const smoke_mod_term_entry: *const fn () callconv(.c) void linksection("__DATA,__mod_term_func") = &onUnload;

comptime {
    @export(&smoke_mod_init_entry, .{ .name = "smoke_mod_init_entry", .visibility = .hidden });
    @export(&smoke_mod_term_entry, .{ .name = "smoke_mod_term_entry", .visibility = .hidden });
}
