const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const module = b.addModule("package_version", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const cli = b.addExecutable(.{ .name = "zig-package-version", .root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    b.installArtifact(cli);
    b.step("check", "Compile the configurable version CLI").dependOn(&cli.step);
    const run = b.addRunArtifact(cli);
    run.addPassthruArgs();
    b.step("run", "Run the version CLI").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = module });
    const run_tests = b.addRunArtifact(tests);
    run_tests.has_side_effects = true;
    const test_step = b.step("test", "Test version parsing, configuration, ownership and CLI updates");
    test_step.dependOn(&run_tests.step);
    const cli_tests = b.addSystemCommand(&.{ "python3", "tests/cli.py" });
    cli_tests.setCwd(b.path("."));
    cli_tests.addArtifactArg(cli);
    cli_tests.has_side_effects = true;
    test_step.dependOn(&cli_tests.step);
}
