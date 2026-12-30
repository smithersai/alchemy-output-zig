const std = @import("std");
const output = @import("alchemy_output");
const Expr = output.Expr;
const Value = output.Value;

fn join(a: std.mem.Allocator, value: Value) !Value {
    if (value != .array or value.array.len != 2) return error.ExpectedPair;
    const pair = value.array;
    if (pair[0] != .text or pair[1] != .text) return error.ExpectedText;
    return .{ .text = try std.mem.join(a, ",", &.{ pair[0].text, pair[1].text }) };
}

pub fn main(init: std.process.Init) !void {
    const chat: Expr = .{ .resource = "chat" };
    const engine: Expr = .{ .resource = "engine" };
    const ids: Expr = .{ .all = &.{ &chat, &engine } };
    const joined: Expr = .{ .map = .{ .input = &ids, .apply = join } };
    const plan: Expr = .{ .named = .{ .input = &joined, .label = "CONFIG_IDS" } };

    var result = try output.evaluate(init.gpa, &plan, &.{
        .{ .key = "chat", .value = .{ .text = "alpha" } },
        .{ .key = "engine", .value = .{ .text = "beta" } },
    });
    defer result.deinit();

    const stdout = std.Io.File.stdout();
    try stdout.writeStreamingAll(init.io, result.value.text);
    try stdout.writeStreamingAll(init.io, "\n");
}
