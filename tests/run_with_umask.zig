//! Restrict only the child CLI's umask, without changing the test runner's mask.
const std = @import("std");
const builtin = @import("builtin");

pub fn main(init: std.process.Init) !void {
    if (builtin.os.tag != .linux) return error.UnsupportedPlatform;
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len < 2) return error.MissingCommand;
    _ = std.os.linux.syscall1(.umask, 0o077);
    return std.process.replace(init.io, .{ .argv = args[1..] });
}
