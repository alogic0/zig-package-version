const std = @import("std");
pub fn build(b: *std.Build) void {
    const optimize = b.standardOptimizeOption(.{});
    const dependency = b.dependency("package_version", .{ .target = b.graph.host, .optimize = optimize });
    const tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("main.zig"),
        .target = b.graph.host,
        .optimize = optimize,
        .imports = &.{.{ .name = "package_version", .module = dependency.module("package_version") }},
    }) });
    const run = b.addRunArtifact(tests);
    run.has_side_effects = true;
    b.step("test", "Verify the independent module API").dependOn(&run.step);
}
