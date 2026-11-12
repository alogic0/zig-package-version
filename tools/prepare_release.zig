//! Archive clean HEAD using the compiler that built this tool. Never publishes.
const std = @import("std");
const options = @import("tool_options");
const support = @import("support.zig");

pub fn main(init: std.process.Init) void {
    prepare(init) catch |err| {
        std.debug.print("prepare-release: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}

fn prepare(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(a);
    if (args.len > 2) {
        std.debug.print("usage: zig build prepare-release -- [OUTPUT_DIRECTORY]\n", .{});
        return error.InvalidArguments;
    }
    const cwd = std.Io.Dir.cwd();
    const root = try cwd.realPathFileAlloc(io, ".", a);
    const git_root = support.trim(try support.run(a, io, &.{ "git", "rev-parse", "--show-toplevel" }, root, init.environ_map));
    if (!std.mem.eql(u8, root, git_root)) return error.NotRepositoryRoot;
    const pinned = support.trim(try support.read(a, io, ".zigversion"));
    const actual = support.trim(try support.run(a, io, &.{ options.compiler, "version" }, root, init.environ_map));
    if (!std.mem.eql(u8, pinned, actual)) {
        std.debug.print("requires Zig {s}, found {s}\n", .{ pinned, actual });
        return error.CompilerMismatch;
    }
    const status = try support.run(a, io, &.{ "git", "status", "--porcelain", "--untracked-files=all" }, root, init.environ_map);
    if (status.len != 0) {
        std.debug.print("requires clean Git HEAD\n", .{});
        return error.DirtyWorkingTree;
    }
    const version = try support.manifestVersion(a, try support.read(a, io, "build.zig.zon"));
    const revision = support.trim(try support.run(a, io, &.{ "git", "rev-parse", "--verify", "HEAD" }, root, init.environ_map));
    const output = try std.fs.path.resolve(a, &.{ root, if (args.len == 2) args[1] else "zig-out/dist" });
    try cwd.createDirPath(io, output);
    const archive_name = try std.fmt.allocPrint(a, "zig-package-version-{s}.tar.gz", .{version});
    const archive_path = try std.fs.path.join(a, &.{ output, archive_name });
    _ = try support.run(a, io, &.{ "git", "archive", "--format=tar.gz", try std.fmt.allocPrint(a, "--output={s}", .{archive_path}), revision }, root, init.environ_map);
    const package_hash = support.trim(try support.run(a, io, &.{ options.compiler, "fetch", archive_path }, root, init.environ_map));
    const prefix = try std.fmt.allocPrint(a, "package_version-{s}-", .{version});
    if (!std.mem.startsWith(u8, package_hash, prefix)) return error.UnexpectedPackageIdentity;
    const receipt = try std.fmt.allocPrint(a, "version={s}\nrevision={s}\nzig={s}\narchive={s}\npackage_hash={s}\n", .{
        version, revision, pinned, archive_name, package_hash,
    });
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ output, "PACKAGE_INFO.txt" }), .data = receipt });
    const checksums = try std.fmt.allocPrint(a, "{s}  {s}\n{s}  PACKAGE_INFO.txt\n", .{
        support.digest(try support.read(a, io, archive_path)), archive_name, support.digest(receipt),
    });
    try cwd.writeFile(io, .{ .sub_path = try std.fs.path.join(a, &.{ output, "SHA256SUMS" }), .data = checksums });
    try std.Io.File.stdout().writeStreamingAll(io, try std.fmt.allocPrint(a, "Prepared {s}\n{s}\n", .{ archive_path, package_hash }));
}
