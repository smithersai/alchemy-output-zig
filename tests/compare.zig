const std = @import("std");
const output = @import("alchemy_output");
const t = std.testing;
const Value = output.Value;
const Expr = output.Expr;
const Field = output.Field;
const Text = []const u8;
const Allocator = std.mem.Allocator;

const Row = struct {
    codes: [4]u8,
    dependencies: []const Text,
    calls: Text,
    result: ?[4]Text,
};

var trace: [8]u8 = undefined;
var count: usize = 0;
fn record(c: u8) void {
    trace[count] = c;
    count += 1;
}

fn shared(_: Allocator, input: Value) !Value {
    record('s');
    return input;
}

fn part(input: Value) !Text {
    return switch (input) {
        .missing, .null_value => "",
        .text => |v| v,
        else => error.UnexpectedType,
    };
}

fn join(a: Allocator, input: Value) !Value {
    record('j');
    const fields = input.array;
    return .{ .text = try std.mem.join(a, ",", &.{ try part(fields[0]), try part(fields[1]) }) };
}

fn first(_: Allocator, input: Value) !Value {
    record('r');
    return input.array[0];
}

fn tagged(a: Allocator, value: Value) !Text {
    return switch (value) {
        .missing => "missing",
        .null_value => "null",
        .text => |text| try std.mem.concat(a, u8, &.{ "text:", text }),
        else => error.UnexpectedType,
    };
}

fn check(row: Row, root: *const Expr) !void {
    const names = [_]Text{ "chat", "engine", "migrated", "compute" };
    var attrs: [4]Field = undefined;
    var fields: [4]Field = undefined;
    var len: usize = 0;
    for (row.codes, 0..) |code, i| {
        if (code == 0) continue;
        const name = names[i];
        attrs[i] = .{ .key = "label", .value = switch (code) {
            4 => .missing,
            5 => .null_value,
            6 => .{ .text = name },
            7 => .{ .text = "β,測試" },
            8 => .{ .text = "" },
            else => .missing,
        } };
        fields[len] = .{ .key = name, .value = switch (code) {
            1 => .missing,
            2 => .null_value,
            3 => .{ .object = &.{} },
            else => .{ .object = attrs[i..][0..1] },
        } };
        len += 1;
    }
    count = 0;
    var deps = try output.dependencies(t.allocator, root);
    defer deps.deinit();
    try t.expectEqual(row.dependencies.len, deps.keys().len);
    for (row.dependencies, deps.keys()) |want, got| try t.expectEqualStrings(want, got);

    if (row.result) |expected| {
        var result = try output.evaluate(t.allocator, root, fields[0..len]);
        defer result.deinit();
        try t.expectEqual(expected.len, result.value.array.len);
        for (expected, result.value.array) |want, got| {
            try t.expectEqualStrings(want, try tagged(result.arena.allocator(), got));
        }
    } else {
        try t.expectError(error.MissingSource, output.evaluate(t.allocator, root, fields[0..len]));
    }
    try t.expectEqualStrings(row.calls, trace[0..count]);
}

test "dependency order, missing sources, mapped values and callback trace match Alchemy" {
    const chat: Expr = .{ .resource = "chat" };
    const engine: Expr = .{ .resource = "engine" };
    const migrated: Expr = .{ .resource = "migrated" };
    const compute: Expr = .{ .resource = "compute" };
    const left: Expr = .{ .prop = .{ .input = &chat, .key = "label" } };
    const right: Expr = .{ .prop = .{ .input = &engine, .key = "label" } };
    const reuse: Expr = .{ .map = .{ .input = &left, .apply = shared } };
    const pair: Expr = .{ .all = &.{ &reuse, &right } };
    const ids: Expr = .{ .map = .{ .input = &pair, .apply = join } };
    const group: Expr = .{ .all = &.{ &reuse, &migrated, &compute } };
    const ready: Expr = .{ .map = .{ .input = &group, .apply = first } };
    const empty: Expr = .{ .literal = .null_value };
    const all: Expr = .{ .all = &.{ &ids, &ready, &reuse, &empty } };
    const root: Expr = .{ .named = .{ .input = &all, .label = "CONFIG_IDS" } };

    const rows = try std.json.parseFromSlice([]Row, t.allocator, @embedFile("rows.json"), .{});
    defer rows.deinit();
    try t.expectEqual(1296, rows.value.len);
    for (rows.value) |row| {
        check(row, &root) catch |err| {
            std.debug.print("fixture {any}\n", .{row.codes});
            return err;
        };
    }
}
