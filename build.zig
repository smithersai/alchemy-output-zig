const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const lib = b.addModule("alchemy_output", .{
        .root_source_file = b.path("src/root.zig"),
        .target = target,
        .optimize = optimize,
    });
    const tests = b.addTest(.{ .root_module = lib });
    b.step("test", "Check graph order, errors, limits and memory ownership").dependOn(&b.addRunArtifact(tests).step);

    const example = b.addExecutable(.{
        .name = "preview",
        .root_module = b.createModule(.{
            .root_source_file = b.path("examples/preview.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "alchemy_output", .module = lib }},
        }),
    });
    b.step("run", "Preview two configured outputs").dependOn(&b.addRunArtifact(example).step);
}
