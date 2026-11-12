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
    b.step("check", "Compile the version updater").dependOn(&cli.step);
    const run = b.addRunArtifact(cli);
    run.addPassthruArgs();
    b.step("run", "Run the version CLI").dependOn(&run.step);
    const tests = b.addTest(.{ .root_module = module });
    const run_tests = b.addRunArtifact(tests);
    run_tests.has_side_effects = true;
    const test_step = b.step("test", "Test version parsing, configuration, ownership and CLI updates");
    test_step.dependOn(&run_tests.step);
    const umask_runner = b.addExecutable(.{ .name = "run-with-umask", .root_module = b.createModule(.{
        .root_source_file = b.path("tests/run_with_umask.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    const cli_options = b.addOptions();
    cli_options.addOptionPath("binary", cli.getEmittedBin());
    cli_options.addOptionPath("umask_runner", umask_runner.getEmittedBin());
    const cli_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/cli.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    cli_tests.root_module.addOptions("test_options", cli_options);
    const run_cli_tests = b.addRunArtifact(cli_tests);
    run_cli_tests.has_side_effects = true;
    test_step.dependOn(&run_cli_tests.step);
}
