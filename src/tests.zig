const std = @import("std");
const api = @import("root.zig");
const t = std.testing;
const a = t.allocator;
const Expr = api.Expr;
const Value = api.Value;
const Field = api.Field;
const Allocator = std.mem.Allocator;

const db: Expr = .{ .resource = "db" };
const id: Expr = .{ .prop = .{ .input = &db, .key = "id" } };
const label: Value = .{ .text = "München" };
const snapshot: []const Field = &.{
    .{ .key = "db", .value = .{ .object = &.{.{ .key = "id", .value = label }} } },
};

test "null and undefined are distinct from a missing resource" {
    try t.expectError(error.MissingSource, api.evaluate(a, &id, &.{}));
    for ([_]Value{ .missing, .null_value, .{ .object = &.{} } }) |value| {
        var result = try api.evaluate(a, &id, &.{.{ .key = "db", .value = value }});
        defer result.deinit();
        try t.expect(result.value == .missing);
    }
    var result = try api.evaluate(a, &db, &.{.{ .key = "db", .value = .null_value }});
    defer result.deinit();
    try t.expect(result.value == .null_value);
}

test "later bindings and fields win, including false" {
    const value: Value = .{ .object = &.{
        .{ .key = "id", .value = .{ .number = 5 } },
        .{ .key = "id", .value = .{ .boolean = false } },
    } };
    var result = try api.evaluate(a, &id, &.{
        .{ .key = "db", .value = .missing },
        .{ .key = "db", .value = value },
    });
    defer result.deinit();
    try t.expect(!result.value.boolean);
    try t.expectError(error.NotAnObject, label.get("length"));
}

test "empty combination returns an empty tuple" {
    const expr: Expr = .{ .all = &.{} };
    var result = try api.evaluate(a, &expr, &.{});
    defer result.deinit();
    try t.expectEqual(0, result.value.array.len);
}

var calls: usize = 0;
fn count(_: Allocator, v: Value) !Value {
    calls += 1;
    return v;
}

test "dependencies deduplicate by name while evaluation repeats shared maps" {
    calls = 0;
    const shared: Expr = .{ .map = .{ .input = &id, .apply = count } };
    const second: Expr = .{ .resource = "cache" };
    const alias: Expr = .{ .resource = "db" };
    const all: Expr = .{ .all = &.{ &shared, &second, &shared, &alias } };
    const named: Expr = .{ .named = .{ .input = &all, .label = "cache" } };
    var deps = try api.dependencies(a, &named);
    defer deps.deinit();
    try t.expectEqual(2, deps.keys().len);
    try t.expectEqualStrings("db", deps.keys()[0]);
    try t.expectEqualStrings("cache", deps.keys()[1]);
    try t.expectEqual(0, calls);
    try t.expectError(error.MissingSource, api.evaluate(a, &named, snapshot));
    try t.expectEqual(1, calls);
    calls = 0;
    var result = try api.evaluate(a, &named, &.{ snapshot[0], .{ .key = "cache", .value = .missing } });
    defer result.deinit();
    try t.expectEqual(2, calls);
    try t.expectEqualStrings("München", result.value.array[2].text);
    try t.expect(result.value.array[1] == .missing);
}

test "cycle detection precedes callbacks and releases partial dependencies" {
    calls = 0;
    const mapped: Expr = .{ .map = .{ .input = &id, .apply = count } };
    var cycle: Expr = undefined;
    cycle = .{ .named = .{ .input = &cycle, .label = "loop" } };
    const all: Expr = .{ .all = &.{ &mapped, &cycle } };
    try t.expectError(error.Cycle, api.evaluate(a, &all, snapshot));
    try t.expectError(error.Cycle, api.dependencies(a, &all));
    try t.expectEqual(0, calls);
}

test "depth includes root and leaf" {
    var chain: [api.max_depth + 1]Expr = undefined;
    chain[0] = .{ .literal = label };
    for (1..chain.len) |i| chain[i] = .{ .named = .{ .input = &chain[i - 1], .label = "x" } };
    var result = try api.evaluate(a, &chain[api.max_depth - 1], &.{});
    defer result.deinit();
    try t.expectEqualStrings(label.text, result.value.text);
    try t.expectError(error.DepthLimit, api.evaluate(a, &chain[api.max_depth], &.{}));
}

test "the visit limit counts shared occurrences" {
    const leaf: Expr = .{ .literal = .missing };
    const inputs = try a.alloc(*const Expr, api.max_visits);
    defer a.free(inputs);
    @memset(inputs, &leaf);
    const valid: Expr = .{ .all = inputs[0 .. inputs.len - 1] };
    const over: Expr = .{ .all = inputs };
    var result = try api.evaluate(a, &valid, &.{});
    defer result.deinit();
    try t.expectEqual(api.max_visits - 1, result.value.array.len);
    try t.expectError(error.VisitLimit, api.evaluate(a, &over, &.{}));
}

fn reject(arena: Allocator, _: Value) !Value {
    _ = try arena.alloc(u8, 1024);
    return error.Refused;
}

test "mapper errors release intermediates and stop later callbacks" {
    calls = 0;
    const bad: Expr = .{ .map = .{ .input = &db, .apply = reject } };
    const next: Expr = .{ .map = .{ .input = &db, .apply = count } };
    const all: Expr = .{ .all = &.{ &bad, &next } };
    try t.expectError(error.Refused, api.evaluate(a, &all, snapshot));
    try t.expectEqual(0, calls);
}

fn copy(arena: Allocator, v: Value) !Value {
    return .{ .text = try arena.dupe(u8, v.text) };
}

fn exercise(allocator: Allocator) !void {
    const mapped: Expr = .{ .map = .{ .input = &id, .apply = copy } };
    const outputs: Expr = .{ .all = &.{ &mapped, &id } };
    const named: Expr = .{ .named = .{ .input = &outputs, .label = "a" } };
    var names = try api.dependencies(allocator, &named);
    defer names.deinit();
    var first = try api.evaluate(allocator, &named, snapshot);
    defer first.deinit();
    var second = try api.evaluate(allocator, &named, snapshot);
    defer second.deinit();
    try t.expect(first.value.array[0].text.ptr != second.value.array[0].text.ptr);
    try t.expectEqualStrings("München", second.value.array[0].text);
}

test "each evaluation owns its arena and allocation failure releases it" {
    try t.checkAllAllocationFailures(a, exercise, .{});
}
