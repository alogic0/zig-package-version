//! Actual CLI acceptance against synthetic files in disposable directories.
const std = @import("std");
const builtin = @import("builtin");
const options = @import("test_options");
const a = std.testing.allocator;
const io = std.testing.io;
const paths = [_][]const u8{ "build.zig.zon", "src/version.zig", "docs/releases.txt" };
const config =
    \\.{ .files = .{
    \\    // The first file supplies the current version.
    \\    .{ .path = "build.zig.zon", .patterns = .{.{ .prefix = "version=\"", .suffix = "\";" }} },
    \\    .{ .path = "src/version.zig", .patterns = .{.{ .prefix = "version=\"", .suffix = "\";" }} },
    \\    .{ .path = "docs/releases.txt", .patterns = .{
    \\        .{ .prefix = "version=\"", .suffix = "\";" },
    \\        .{ .prefix = "archive=", .suffix = ";" },
    \\    } },
    \\} }
;

const Snapshot = struct {
    const Entry = struct { bytes: []u8, mode: std.posix.mode_t };
    entries: [paths.len]?Entry = @splat(null),

    fn deinit(self: Snapshot) void {
        for (self.entries) |entry| if (entry) |file| a.free(file.bytes);
    }

    fn expectEqual(self: Snapshot, other: Snapshot) !void {
        for (self.entries, other.entries) |expected, actual| {
            try std.testing.expectEqual(expected == null, actual == null);
            if (expected) |file| {
                try std.testing.expectEqualStrings(file.bytes, actual.?.bytes);
                try std.testing.expectEqual(file.mode, actual.?.mode);
            }
        }
    }
};

const Fixture = struct {
    temp: std.testing.TmpDir,

    fn init() !Fixture {
        if (builtin.os.tag != .linux) return error.SkipZigTest;
        var self: Fixture = .{ .temp = std.testing.tmpDir(.{}) };
        errdefer self.temp.cleanup();
        try self.write("versions.zon", config);
        try self.temp.dir.createDirPath(io, "src");
        try self.temp.dir.createDirPath(io, "docs");
        for (paths, 0..) |path, index| {
            const contents = try std.fmt.allocPrint(a, "before café\nversion=\"1.2.3\";\n{s}after: unrelated 9.9.9\n", .{
                if (index == 2) "archive=1.2.3;\n" else "",
            });
            defer a.free(contents);
            try self.write(path, contents);
            try self.chmod(path, 0o640);
        }
        return self;
    }

    fn write(self: Fixture, path: []const u8, bytes: []const u8) !void {
        try self.temp.dir.writeFile(io, .{ .sub_path = path, .data = bytes });
    }

    fn chmod(self: Fixture, path: []const u8, mode: std.posix.mode_t) !void {
        const file = try self.temp.dir.openFile(io, path, .{});
        defer file.close(io);
        try file.setPermissions(io, .fromMode(mode));
    }

    fn snapshot(self: Fixture) !Snapshot {
        var result: Snapshot = .{};
        errdefer result.deinit();
        for (paths, 0..) |path, index| {
            const file = self.temp.dir.openFile(io, path, .{}) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return err,
            };
            defer file.close(io);
            const mode = (try file.stat(io)).permissions.toMode() & 0o7777;
            result.entries[index] = .{
                .bytes = try self.temp.dir.readFileAlloc(io, path, a, .limited(2 * 1024 * 1024)),
                .mode = mode,
            };
        }
        return result;
    }

    fn run(self: Fixture, args: []const []const u8, restrictive_umask: bool) !std.process.RunResult {
        var argv: std.ArrayList([]const u8) = .empty;
        defer argv.deinit(a);
        if (restrictive_umask) try argv.append(a, options.umask_runner);
        try argv.appendSlice(a, &.{ options.binary, "--config", "versions.zon" });
        try argv.appendSlice(a, args);
        return capture(self.temp.dir, argv.items);
    }

    fn expectFailure(self: Fixture, args: []const []const u8, diagnostic: []const u8, restrictive_umask: bool) !void {
        const before = try self.snapshot();
        defer before.deinit();
        const result = try self.run(args, restrictive_umask);
        defer freeResult(result);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 1 }, result.term);
        try std.testing.expectEqualStrings("", result.stdout);
        try std.testing.expect(std.mem.indexOf(u8, result.stderr, diagnostic) != null);
        const after = try self.snapshot();
        defer after.deinit();
        try before.expectEqual(after);
    }
};

fn capture(dir: std.Io.Dir, argv: []const []const u8) !std.process.RunResult {
    // Build options can contain cache-relative paths; resolve before changing cwd.
    const binary = try std.Io.Dir.cwd().realPathFileAlloc(io, options.binary, a);
    defer a.free(binary);
    const runner = try std.Io.Dir.cwd().realPathFileAlloc(io, options.umask_runner, a);
    defer a.free(runner);
    const resolved = try a.dupe([]const u8, argv);
    defer a.free(resolved);
    for (resolved) |*arg| {
        if (std.mem.eql(u8, arg.*, options.binary)) arg.* = binary;
        if (std.mem.eql(u8, arg.*, options.umask_runner)) arg.* = runner;
    }
    return std.process.run(a, io, .{
        .argv = resolved,
        .cwd = .{ .dir = dir },
        .stdout_limit = .limited(64 * 1024),
        .stderr_limit = .limited(64 * 1024),
        .timeout = .{ .duration = .{ .raw = .fromSeconds(15), .clock = .awake } },
    });
}

fn freeResult(result: std.process.RunResult) void {
    a.free(result.stdout);
    a.free(result.stderr);
}

fn expectSuccess(result: std.process.RunResult, output: []const u8) !void {
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, result.term);
    try std.testing.expectEqualStrings(output, result.stdout);
    try std.testing.expectEqualStrings("", result.stderr);
}

test "default and get are read only" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const before = try f.snapshot();
    defer before.deinit();
    for ([_][]const []const u8{ &.{}, &.{"get"} }) |args| {
        const result = try f.run(args, false);
        defer freeResult(result);
        try expectSuccess(result, "1.2.3\n");
        const after = try f.snapshot();
        defer after.deinit();
        try before.expectEqual(after);
    }
}

test "set replaces every marker and preserves other bytes and modes" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const before = try f.snapshot();
    defer before.deinit();
    const result = try f.run(&.{ "set", "1.2.4" }, false);
    defer freeResult(result);
    try expectSuccess(result, "package version: 1.2.3 -> 1.2.4\n");
    const after = try f.snapshot();
    defer after.deinit();
    for (before.entries, after.entries) |old, updated| {
        const expected = try std.mem.replaceOwned(u8, a, old.?.bytes, "1.2.3", "1.2.4");
        defer a.free(expected);
        try std.testing.expectEqualStrings(expected, updated.?.bytes);
        try std.testing.expectEqual(old.?.mode, updated.?.mode);
    }
    const get = try f.run(&.{"get"}, false);
    defer freeResult(get);
    try expectSuccess(get, "1.2.4\n");
}

test "setting the same version is idempotent" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const before = try f.snapshot();
    defer before.deinit();
    for (0..2) |_| {
        const result = try f.run(&.{ "set", "1.2.3" }, false);
        defer freeResult(result);
        try expectSuccess(result, "package version synchronized at 1.2.3\n");
        const after = try f.snapshot();
        defer after.deinit();
        try before.expectEqual(after);
    }
}

test "restrictive umask preserves permissions on set and rollback" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    for (paths) |path| try f.chmod(path, 0o664);
    const result = try f.run(&.{ "set", "1.2.4" }, true);
    defer freeResult(result);
    try expectSuccess(result, "package version: 1.2.3 -> 1.2.4\n");
    const after = try f.snapshot();
    defer after.deinit();
    for (after.entries) |entry| try std.testing.expectEqual(@as(std.posix.mode_t, 0o664), entry.?.mode);
    if (std.os.linux.geteuid() == 0) return error.SkipZigTest;
    const dir = try f.temp.dir.openDir(io, "docs", .{ .iterate = true });
    defer dir.close(io);
    try dir.setPermissions(io, .fromMode(0o555));
    defer dir.setPermissions(io, .fromMode(0o755)) catch unreachable;
    try f.expectFailure(&.{ "set", "1.2.5" }, "earlier writes were rolled back", true);
}

test "mismatch reports once per file and set repairs" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.write(paths[2], "version=\"1.2.2\"; archive=1.2.2;");
    try f.expectFailure(&.{"get"}, "version: docs/releases.txt (1.2.2) != build.zig.zon (1.2.3)\n", false);
    const mismatch = try f.run(&.{"get"}, false);
    defer freeResult(mismatch);
    try std.testing.expectEqualStrings("version: docs/releases.txt (1.2.2) != build.zig.zon (1.2.3)\n", mismatch.stderr);
    const result = try f.run(&.{ "set", "1.2.4" }, false);
    defer freeResult(result);
    try expectSuccess(result, "package version: 1.2.3 -> 1.2.4\n");
    const get = try f.run(&.{}, false);
    defer freeResult(get);
    try expectSuccess(get, "1.2.4\n");
}

test "invalid versions fail before writing" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    for ([_][]const u8{ "1.2", "01.2.3", "1.02.3", "1.2.03", "1.2.65536", "1.2.3-beta", "1.2.3+build", "-1.2.3", "1.2.3\n" }) |version| {
        try f.expectFailure(&.{ "set", version }, "invalid version", false);
    }
}

test "late invalid existing version fails before writing" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.write(paths[2], "version=\"invalid\"; archive=invalid;");
    try f.expectFailure(&.{ "set", "1.2.4" }, "invalid existing version", false);
}

test "missing duplicate and empty markers fail before writing" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const cases = .{
        .{ "no markers", "MissingVersion" },
        .{ "version=\"1.2.3\"; archive=1.2.3; version=\"1.2.3\";", "DuplicateVersionMarker" },
        .{ "version=\"\"; archive=;", "InvalidVersion" },
    };
    inline for (cases) |case| {
        try f.write(paths[2], case[0]);
        try f.expectFailure(&.{ "set", "1.2.4" }, case[1], false);
    }
}

test "missing and oversized files fail before writing" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.temp.dir.deleteFile(io, paths[2]);
    try f.expectFailure(&.{ "set", "1.2.4" }, "cannot read", false);
    const bytes = try a.alloc(u8, 1024 * 1024 + 1);
    defer a.free(bytes);
    @memset(bytes, 'x');
    try f.write(paths[2], bytes);
    try f.expectFailure(&.{ "set", "1.2.4" }, "cannot read", false);
}

test "late write failure rolls back earlier writes" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    if (std.os.linux.geteuid() == 0) return error.SkipZigTest;
    const dir = try f.temp.dir.openDir(io, "docs", .{ .iterate = true });
    defer dir.close(io);
    try dir.setPermissions(io, .fromMode(0o555));
    defer dir.setPermissions(io, .fromMode(0o755)) catch unreachable;
    try f.expectFailure(&.{ "set", "1.2.4" }, "earlier writes were rolled back", false);
}

test "invalid configuration never writes" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const cases = [_][]const u8{
        ".{}",
        ".{.{ .path = \"version\", .patterns = .{} }}",
        ".{.{ .path = \"../version\", .patterns = .{.{ .prefix = \"v=\", .suffix = \";\" }} }}",
        ".{.{ .path = \"version\", .patterns = .{.{ .prefix = \"\", .suffix = \";\" }} }}",
        ".{.{ .path = \"version\", .patterns = .{.{ .prefix = \"v=\", .suffix = \";\" }} }, .{ .path = \"version\", .patterns = .{.{ .prefix = \"v=\", .suffix = \";\" }} }}",
    };
    for (cases) |files| {
        const bytes = try std.fmt.allocPrint(a, ".{{ .files = {s} }}", .{files});
        defer a.free(bytes);
        try f.write("versions.zon", bytes);
        try f.expectFailure(&.{ "set", "1.2.4" }, "invalid file configuration", false);
    }
}

test "usage help and malformed ZON never write" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.expectFailure(&.{ "bump", "patch" }, "usage: version", false);
    try f.temp.dir.deleteFile(io, "versions.zon");
    const help = try capture(f.temp.dir, &.{ options.binary, "--help" });
    defer freeResult(help);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, help.term);
    try std.testing.expectEqualStrings("", help.stderr);
    try std.testing.expect(std.mem.indexOf(u8, help.stdout, "--config") != null);
    try std.testing.expect(std.mem.indexOf(u8, help.stdout, "versions.zon") != null);
    const missing_config_arg = try capture(f.temp.dir, &.{ options.binary, "--config" });
    defer freeResult(missing_config_arg);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 1 }, missing_config_arg.term);
    try std.testing.expectEqualStrings("", missing_config_arg.stdout);
    try std.testing.expect(std.mem.indexOf(u8, missing_config_arg.stderr, "Usage:") != null);
    for ([_][]const u8{ ".{", ".{ .unknown = 1 }", ".{ .files = 1 }", ".{ .files = .{}, .typo = true }" }) |bytes| {
        try f.write("versions.zon", bytes);
        try f.expectFailure(&.{ "set", "1.2.4" }, "versions.zon:1:", false);
    }
}

test "default versions.zon supports get and set without config arguments" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    const before = try f.snapshot();
    defer before.deinit();
    const get = try capture(f.temp.dir, &.{options.binary});
    defer freeResult(get);
    try expectSuccess(get, "1.2.3\n");
    const unchanged = try f.snapshot();
    defer unchanged.deinit();
    try before.expectEqual(unchanged);
    const set = try capture(f.temp.dir, &.{ options.binary, "set", "1.2.4" });
    defer freeResult(set);
    try expectSuccess(set, "package version: 1.2.3 -> 1.2.4\n");
    const after = try capture(f.temp.dir, &.{ options.binary, "get" });
    defer freeResult(after);
    try expectSuccess(after, "1.2.4\n");
}

test "config override keeps file paths relative to the working directory" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.temp.dir.createDirPath(io, "config");
    try f.write("config/project.zon", config);
    try f.write("versions.zon", "invalid default config must not be read");
    const set = try capture(f.temp.dir, &.{ options.binary, "--config", "config/project.zon", "set", "1.2.4" });
    defer freeResult(set);
    try expectSuccess(set, "package version: 1.2.3 -> 1.2.4\n");
    const get = try capture(f.temp.dir, &.{ options.binary, "--config", "config/project.zon", "get" });
    defer freeResult(get);
    try expectSuccess(get, "1.2.4\n");
}

test "missing and oversized ZON configs fail before writing" {
    var f = try Fixture.init();
    defer f.temp.cleanup();
    try f.temp.dir.deleteFile(io, "versions.zon");
    try f.expectFailure(&.{ "set", "1.2.4" }, "FileNotFound", false);
    const bytes = try a.alloc(u8, 1024 * 1024 + 1);
    defer a.free(bytes);
    @memset(bytes, ' ');
    try f.write("versions.zon", bytes);
    try f.expectFailure(&.{ "set", "1.2.4" }, "StreamTooLong", false);
}
