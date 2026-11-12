//! Verify clean-HEAD archives, extracted sources and an isolated archive consumer.
const std = @import("std");
const options = @import("test_options");
const support = @import("tool_support");
const io = std.testing.io;

test "source distribution is reproducible and usable as an archive dependency" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const cwd = std.Io.Dir.cwd();
    const root = try cwd.realPathFileAlloc(io, ".", a);
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const workspace = try temp.dir.realPathFileAlloc(io, ".", a);
    var env = try std.testing.environ.createMap(a);
    defer env.deinit();
    _ = env.swapRemove("ZIG_LOCAL_CACHE_DIR");
    _ = env.swapRemove("ZIG_LOCAL_PKG_DIR");
    try env.put("ZIG_GLOBAL_CACHE_DIR", try std.fs.path.join(a, &.{ workspace, "prepare-cache" }));
    const first = try std.fs.path.join(a, &.{ workspace, "first" });
    const second = try std.fs.path.join(a, &.{ workspace, "second" });
    for ([_][]const u8{ first, second }) |output| {
        _ = try support.run(a, io, &.{ options.prepare, output }, root, &env);
    }
    const version = try support.manifestVersion(a, try support.read(a, io, "build.zig.zon"));
    const archive_name = try std.fmt.allocPrint(a, "zig-package-version-{s}.tar.gz", .{version});
    for ([_][]const u8{ archive_name, "SHA256SUMS", "PACKAGE_INFO.txt" }) |name| {
        try std.testing.expectEqualSlices(u8, try support.read(a, io, try std.fs.path.join(a, &.{ first, name })), try support.read(a, io, try std.fs.path.join(a, &.{ second, name })));
    }
    const archive_bytes = try support.read(a, io, try std.fs.path.join(a, &.{ first, archive_name }));
    const receipt = try support.read(a, io, try std.fs.path.join(a, &.{ first, "PACKAGE_INFO.txt" }));
    const checksums = try std.fmt.allocPrint(a, "{s}  {s}\n{s}  PACKAGE_INFO.txt\n", .{
        support.digest(archive_bytes), archive_name, support.digest(receipt),
    });
    try std.testing.expectEqualStrings(checksums, try support.read(a, io, try std.fs.path.join(a, &.{ first, "SHA256SUMS" })));
    var info = std.StringHashMap([]const u8).init(a);
    var lines = std.mem.tokenizeScalar(u8, receipt, '\n');
    while (lines.next()) |line| {
        const separator = std.mem.indexOfScalar(u8, line, '=') orelse return error.InvalidReceipt;
        const entry = try info.getOrPut(line[0..separator]);
        try std.testing.expect(!entry.found_existing);
        entry.value_ptr.* = line[separator + 1 ..];
    }
    try std.testing.expectEqual(@as(usize, 5), info.count());
    try std.testing.expectEqualStrings(version, info.get("version") orelse return error.InvalidReceipt);
    try std.testing.expectEqualStrings(archive_name, info.get("archive") orelse return error.InvalidReceipt);
    try std.testing.expectEqualStrings(support.trim(try support.read(a, io, ".zigversion")), info.get("zig") orelse return error.InvalidReceipt);
    try std.testing.expectEqualStrings(support.trim(try support.run(a, io, &.{ "git", "rev-parse", "HEAD" }, root, &env)), info.get("revision") orelse return error.InvalidReceipt);
    const hash = info.get("package_hash") orelse return error.InvalidReceipt;
    try std.testing.expect(std.mem.startsWith(u8, hash, try std.fmt.allocPrint(a, "package_version-{s}-", .{version})));

    const source = try std.fs.path.join(a, &.{ workspace, "source" });
    var source_dir = try cwd.createDirPathOpen(io, source, .{});
    defer source_dir.close(io);
    try extract(source_dir, archive_bytes, 0);
    const retained = [_][]const u8{
        "build.zig",         "build.zig.zon", ".zigversion",     "src/root.zig", "LICENSE",      "NOTICE",
        "README.md",         "DESIGN.md",     "CONTRIBUTING.md", "CHANGELOG.md", "RELEASING.md", "tools/prepare_release.zig",
        "tools/support.zig",
    };
    for (retained) |name| {
        try std.testing.expectEqualSlices(u8, try support.read(a, io, name), try support.read(a, io, try std.fs.path.join(a, &.{ source, name })));
    }
    try env.put("ZIG_GLOBAL_CACHE_DIR", try std.fs.path.join(a, &.{ workspace, "source-cache" }));
    for ([_][]const u8{ "-Doptimize=Debug", "-Doptimize=ReleaseSafe" }) |mode| {
        _ = try support.run(a, io, &.{ options.compiler, "build", "test", "check", mode, "--summary", "all" }, source, &env);
        _ = try support.run(a, io, &.{ options.compiler, "build", "test", mode, "--summary", "all" }, try std.fs.path.join(a, &.{ source, "tests/package" }), &env);
    }

    // No path dependency or previously populated package cache is available here.
    const consumer = try std.fs.path.join(a, &.{ workspace, "consumer" });
    var consumer_dir = try cwd.createDirPathOpen(io, consumer, .{});
    defer consumer_dir.close(io);
    try consumer_dir.createDirPath(io, "vendor");
    for ([_][]const u8{ "build.zig", "main.zig" }) |name| {
        try consumer_dir.writeFile(io, .{
            .sub_path = name,
            .data = try support.read(a, io, try std.fs.path.join(a, &.{ source, "tests/package", name })),
        });
    }
    const manifest = try support.read(a, io, try std.fs.path.join(a, &.{ source, "tests/package/build.zig.zon" }));
    const path_dependency = ".path = \"../..\"";
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, manifest, path_dependency));
    const archive_dependency = try std.fmt.allocPrint(a, ".url = \"file:vendor/{s}\", .hash = \"{s}\"", .{ archive_name, hash });
    try consumer_dir.writeFile(io, .{ .sub_path = "build.zig.zon", .data = try std.mem.replaceOwned(u8, a, manifest, path_dependency, archive_dependency) });
    try consumer_dir.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ "vendor", archive_name }), .data = archive_bytes });
    const cache = try std.fs.path.join(a, &.{ workspace, "consumer-cache" });
    try std.testing.expectError(error.FileNotFound, cwd.access(io, cache, .{}));
    try env.put("ZIG_GLOBAL_CACHE_DIR", cache);
    for ([_][]const u8{ "-Doptimize=Debug", "-Doptimize=ReleaseSafe" }) |mode| {
        _ = try support.run(a, io, &.{ options.compiler, "build", "test", mode, "--summary", "all" }, consumer, &env);
    }
    // Zig 0.17 stores fetched packages as tarballs with a hash-named root.
    const fetched = try std.fs.path.join(a, &.{ workspace, "fetched" });
    var fetched_dir = try cwd.createDirPathOpen(io, fetched, .{});
    defer fetched_dir.close(io);
    const cached_archive = try std.fs.path.join(a, &.{ cache, "p", try std.fmt.allocPrint(a, "{s}.tar.gz", .{hash}) });
    try extract(fetched_dir, try support.read(a, io, cached_archive), 1);
    for (retained) |name| {
        try std.testing.expectEqualSlices(u8, try support.read(a, io, try std.fs.path.join(a, &.{ source, name })), try support.read(a, io, try std.fs.path.join(a, &.{ fetched, name })));
    }
}

fn extract(dir: std.Io.Dir, bytes: []const u8, strip_components: u32) !void {
    var input = std.Io.Reader.fixed(bytes);
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var gzip = std.compress.flate.Decompress.init(&input, .gzip, &window);
    try std.tar.extract(io, dir, &gzip.reader, .{ .strip_components = strip_components });
}
