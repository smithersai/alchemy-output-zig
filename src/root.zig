//! Evaluate a pure Alchemy Output expression against an in-memory snapshot.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Text = []const u8;

pub const Field = struct { key: Text, value: Value };

/// missing represents JavaScript undefined. It is distinct from null and
/// from a resource that has no binding in the snapshot.
pub const Value = union(enum) {
    missing,
    null_value,
    boolean: bool,
    number: f64,
    text: Text,
    object: []const Field,
    array: []const Value,

    /// Read a named data field. There is no JavaScript prototype lookup.
    pub fn get(self: Value, key: Text) error{NotAnObject}!Value {
        return switch (self) {
            .object => |fields| lookup(fields, key) orelse .missing,
            .missing, .null_value => .missing,
            else => error.NotAnObject,
        };
    }
};

fn lookup(fields: []const Field, key: Text) ?Value {
    var i = fields.len;
    while (i != 0) {
        i -= 1;
        if (std.mem.eql(u8, fields[i].key, key)) return fields[i].value;
    }
    return null;
}

/// A mapper can borrow input storage or allocate through the supplied arena.
/// Do not retain that allocator, mutate the graph, or return stack addresses.
pub const Mapper = *const fn (Allocator, Value) anyerror!Value;

/// Expressions, including their child slices, are immutable borrowed data.
/// A named expression carries a label. Its value is exactly its input's value.
pub const Expr = union(enum) {
    literal: Value,
    resource: Text,
    prop: struct { input: *const Expr, key: Text },
    named: struct { input: *const Expr, label: Text },
    map: struct { input: *const Expr, apply: Mapper },
    all: []const *const Expr,
};

pub const max_depth = 128;
pub const max_visits = 65_536;
pub const GraphError = error{ Cycle, DepthLimit, VisitLimit, OutOfMemory };

/// The list owns its index and borrows key bytes from the graph.
pub const Dependencies = struct {
    index: std.StringArrayHashMapUnmanaged(void) = .empty,
    allocator: Allocator,

    pub fn keys(self: *const Dependencies) []const Text {
        return self.index.keys();
    }

    pub fn deinit(self: *Dependencies) void {
        self.index.deinit(self.allocator);
        self.* = undefined;
    }
};

/// Collect resource names in first encounter order without calling any mapper.
pub fn dependencies(allocator: Allocator, root: *const Expr) GraphError!Dependencies {
    var result: Dependencies = .{ .allocator = allocator };
    errdefer result.deinit();
    var check: Check = .{ .names = &result };
    try check.visit(root, 0);
    return result;
}

const Check = struct {
    names: ?*Dependencies = null,
    ancestors: [max_depth]*const Expr = undefined,
    remaining: usize = max_visits,

    fn visit(self: *Check, expr: *const Expr, depth: usize) GraphError!void {
        if (depth == max_depth) return error.DepthLimit;
        if (self.remaining == 0) return error.VisitLimit;
        self.remaining -= 1;
        // Check only the current path. Shared children are evaluated per edge.
        for (self.ancestors[0..depth]) |ancestor| if (ancestor == expr) return error.Cycle;
        self.ancestors[depth] = expr;
        switch (expr.*) {
            .resource => |key| if (self.names) |names| try names.index.put(names.allocator, key, {}),
            .literal => {},
            .prop => |node| try self.visit(node.input, depth + 1),
            .named => |node| try self.visit(node.input, depth + 1),
            .map => |node| try self.visit(node.input, depth + 1),
            .all => |inputs| for (inputs) |child| try self.visit(child, depth + 1),
        }
    }
};

/// Owns all intermediate tuples and mapper allocations. Borrowed data from
/// literals, bindings and callbacks must outlive the result. Release once.
pub const Result = struct {
    arena: std.heap.ArenaAllocator,
    value: Value,

    pub fn deinit(self: *Result) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

/// Validate the whole graph first. Then evaluate left to right, stopping at
/// the first missing resource, type error, allocation failure or mapper error.
pub fn evaluate(allocator: Allocator, root: *const Expr, bindings: []const Field) !Result {
    var check: Check = .{};
    try check.visit(root, 0);
    var result: Result = .{ .arena = .init(allocator), .value = undefined };
    errdefer result.deinit();
    result.value = try resolve(result.arena.allocator(), root, bindings);
    return result;
}

fn resolve(a: Allocator, expr: *const Expr, bindings: []const Field) anyerror!Value {
    return switch (expr.*) {
        .literal => |value| value,
        .resource => |key| lookup(bindings, key) orelse error.MissingSource,
        .prop => |node| (try resolve(a, node.input, bindings)).get(node.key),
        .named => |node| resolve(a, node.input, bindings),
        .map => |node| node.apply(a, try resolve(a, node.input, bindings)),
        .all => |inputs| blk: {
            const items = try a.alloc(Value, inputs.len);
            for (inputs, items) |child, *slot| slot.* = try resolve(a, child, bindings);
            break :blk .{ .array = items };
        },
    };
}

test {
    _ = @import("tests.zig");
}
