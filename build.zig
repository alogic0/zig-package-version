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
    const check = b.step("check", "Compile the CLI and release tools");
    check.dependOn(&cli.step);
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

    const tool_options = b.addOptions();
    tool_options.addOption([]const u8, "compiler", b.graph.zig_exe);
    const prepare = b.addExecutable(.{ .name = "prepare-release", .root_module = b.createModule(.{
        .root_source_file = b.path("tools/prepare_release.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    prepare.root_module.addOptions("tool_options", tool_options);
    check.dependOn(&prepare.step);
    const run_prepare = b.addRunArtifact(prepare);
    run_prepare.setCwd(b.path("."));
    run_prepare.addPassthruArgs();
    run_prepare.has_side_effects = true;
    b.step("prepare-release", "Archive clean HEAD and write checksum/package receipts").dependOn(&run_prepare.step);

    const release_options = b.addOptions();
    release_options.addOption([]const u8, "compiler", b.graph.zig_exe);
    release_options.addOptionPath("prepare", prepare.getEmittedBin());
    const release_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tests/release.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }) });
    release_tests.root_module.addOptions("test_options", release_options);
    release_tests.root_module.addImport("tool_support", b.createModule(.{
        .root_source_file = b.path("tools/support.zig"),
        .target = b.graph.host,
        .optimize = optimize,
    }));
    check.dependOn(&release_tests.step);
    const run_release_tests = b.addRunArtifact(release_tests);
    run_release_tests.setCwd(b.path("."));
    run_release_tests.has_side_effects = true;
    b.step("test-release", "Verify clean-HEAD archives and isolated package consumers").dependOn(&run_release_tests.step);
}
