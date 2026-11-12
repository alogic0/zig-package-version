//! Small std-only helpers for the release tools and their acceptance tests.
const std = @import("std");

pub fn run(a: std.mem.Allocator, io: std.Io, argv: []const []const u8, cwd: []const u8, env: *const std.process.Environ.Map) ![]u8 {
    const printable = try std.json.Stringify.valueAlloc(a, argv, .{});
    defer a.free(printable);
    std.debug.print("command {s} in {s}\n", .{ printable, cwd });
    const result = try std.process.run(a, io, .{
        .argv = argv,
        .cwd = .{ .path = cwd },
        .environ_map = env,
        .stdout_limit = .limited(16 * 1024 * 1024),
        .stderr_limit = .limited(16 * 1024 * 1024),
        .timeout = .{ .duration = .{ .raw = .fromSeconds(240), .clock = .awake } },
    });
    defer a.free(result.stderr);
    errdefer a.free(result.stdout);
    if (result.stderr.len != 0) try std.Io.File.stderr().writeStreamingAll(io, result.stderr);
    if (result.term != .exited or result.term.exited != 0) {
        try std.Io.File.stderr().writeStreamingAll(io, result.stdout);
        std.debug.print("command failed: {any}\n", .{result.term});
        return error.CommandFailed;
    }
    return result.stdout;
}

pub fn read(a: std.mem.Allocator, io: std.Io, path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(io, path, a, .limited(32 * 1024 * 1024));
}

pub fn trim(bytes: []const u8) []const u8 {
    return std.mem.trim(u8, bytes, "\r\n");
}

pub fn digest(bytes: []const u8) [64]u8 {
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &hash, .{});
    return std.fmt.bytesToHex(hash, .lower);
}

/// The caller uses an arena for both parse results and diagnostics.
pub fn manifestVersion(a: std.mem.Allocator, source: []const u8) ![]const u8 {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const manifest = try std.zon.parse.fromSlice(struct { version: []const u8 }, .{
        .gpa = a,
        .arena = a,
        .source = try a.dupeSentinel(u8, source, 0),
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    });
    const version = try std.SemanticVersion.parse(manifest.version);
    const canonical = try std.fmt.allocPrint(a, "{d}.{d}.{d}", .{ version.major, version.minor, version.patch });
    if (!std.mem.eql(u8, canonical, manifest.version)) return error.InvalidPackageVersion;
    return manifest.version;
}
