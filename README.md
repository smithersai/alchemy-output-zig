# Alchemy Output for Zig

Preview values computed from an in-memory resource snapshot. Combine
outputs, read fields, map values and inspect dependencies. The library
uses the Zig standard library. It never reads environment variables,
connects to a provider, deploys resources or writes state.

## Preview two IDs

Start in an empty directory on Linux with Git, Bash, GNU sed and Zig 0.17.1.
The first build can take a few minutes. Once cloned, this example works offline.

```bash
git clone https://github.com/smithersai/alchemy-output-zig.git
cd alchemy-output-zig
zig build run
```

Expect `alpha,beta`. The [example](examples/preview.zig) joins values in
expression order. Try changing the second value, then remove its binding
by giving the key a different name.

```bash
sed -i 's/"beta"/"gamma"/' examples/preview.zig
zig build run
sed -i 's/\.key = "engine"/.key = "other"/' examples/preview.zig
zig build run
```

The first run prints `alpha,gamma`. The second must exit with an error
containing `MissingSource`. Restore only the example in this fresh clone.

```bash
git restore examples/preview.zig
zig build run
```

Expect `alpha,beta` again.

## Try a separate consumer

From the clone, compile a test against the public root. This checks that
a missing property is distinct from a missing resource.

```bash
scratch=$(mktemp -d)
cat > "$scratch/consumer.zig" <<'ZIG'
const std = @import("std");
const output = @import("alchemy_output");

test "inspect the plan before supplying a snapshot" {
    const source: output.Expr = .{ .resource = "chat" };
    const id: output.Expr = .{ .prop = .{ .input = &source, .key = "id" } };
    const a = std.testing.allocator;
    var deps = try output.dependencies(a, &id);
    defer deps.deinit();
    try std.testing.expectEqualStrings("chat", deps.keys()[0]);
    try std.testing.expectError(error.MissingSource, output.evaluate(a, &id, &.{}));
    var result = try output.evaluate(a, &id, &.{
        .{ .key = "chat", .value = .{ .object = &.{} } },
    });
    defer result.deinit();
    try std.testing.expect(result.value == .missing);
}
ZIG
zig test --dep alchemy_output -Mroot="$scratch/consumer.zig" -Malchemy_output=src/root.zig
rm "$scratch/consumer.zig"
rmdir "$scratch"
```

Expect one passing consumer test. For a Zig build dependency, pin the
repository revision and the Zig package hash. Both the package name and
the exported module are `alchemy_output`.

## Evaluation rules

- `literal` returns a value. `resource` looks up a full resource name.
  A present binding may explicitly contain `missing` or `null_value`.
  Later duplicate fields and bindings win. Text keys match byte for byte.
- `prop` reads an object field. A missing field or a null or missing
  input yields `missing`. Arrays, numbers, booleans and strings produce
  `NotAnObject`. Use a mapper for array indices.
- `all` evaluates entries left to right and stops on the first error.
  A shared expression runs once per occurrence. `map` calls a Zig
  function and propagates its errors. `named` leaves the value unchanged.
- `dependencies` returns each resource once, in first encounter order.
  It never invokes a mapper. Integer-like keys retain discovery order.
- The graph can have up to 128 nodes on one path and 65,536 visits
  counting repeated edges. Validation precedes callbacks. Invalid graphs
  return `Cycle`, `DepthLimit` or `VisitLimit`. These limits do not bound
  memory allocated by a mapper or the size of the supplied snapshot.
- Keep the graph immutable during use. The input slices, field names,
  bound values and borrowed callback data must outlive any returned
  references. Mappers can allocate through their supplied arena. Never
  retain that allocator or return addresses into a local stack frame.
  Release each result once with `deinit()`. Do not copy a live owner.

## Verify the release

```bash
zig build test --summary all
zig build test -Doptimize=ReleaseSafe --summary all
bash tests/starter.sh
```

Expect ten passing tests per mode and
`PASS standalone consumer, edit, missing resource, restoration`.
For the reference comparison, add Node 24.22.2, npm 11.19.1 and access to
the npm registry. Run `bash tests/compare.sh`. It installs two locked
reference versions in temporary directories with lifecycle scripts disabled.
Each prints `Alchemy reference cases 1296 resolved 576`. The traces must
agree and the Zig comparison must pass.

The comparison uses Alchemy 2.0.0-beta.84 with Effect 4.0.5 and beta.85
with Effect 4.1.1. It exercises a pair joined with a comma and a value
selected only after two other dependencies resolve. It checks synthetic
resource names, missing values, callback order and dependency discovery.
The host still owns JavaScript closures, effects, reference resolution,
provider bindings, secret handling, persistence and deployment. This is a
read-only comparison for those two graph patterns.

In a disposable clone, remove build products with
`rm -rf .zig-cache zig-out` and run `zig build run` for a clean rebuild.
Expect `alpha,beta`. To roll back an application trial, restore the
previous dependency pin and import together. There is no state to convert.

[Source](src/root.zig) · [Release notes](CHANGELOG.md) · [MIT license](LICENSE)
