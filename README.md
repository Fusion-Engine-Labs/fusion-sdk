# Fusion SDK

A small Zig gameplay SDK for independently built native game libraries. A
ReleaseFast editor/runtime can load a Debug game using the same SDK ABI.

Component types, math, keyboard keys, and schema derivation are defined here
once. The runtime re-exports these exact definitions. Game code imports
`fusion_sdk`, not `fusion_runtime`.

## Usage
`create` writes a manifest, a default scene, and a game package (`build.zig`,
`src/game.zig`). Press Play to build and run it; compile errors appear in the
Console. To build the game against a local SDK checkout instead of the pinned
one, use `create ../game --sdk-path ../fusion-sdk`.

## Boundary

`abi.zig` defines the C-compatible host/game function tables. Export the game table
with `comptime { sdk.exportGame(&module); }`; the host rejects a library built
against a different ABI version.
Host tables and frame pointers are borrowed for the current callback only.

`wire.zig` derives a canonical little-endian byte representation from ordinary
Zig values. It encodes fields in declaration order, recursively, without native
padding or addresses. A generated layout fingerprint checks component resolution.
There are no second declarations of built-in components and no requirement to
convert gameplay structs to `extern struct`.

The host owns the ECS, allocators, schemas, and codecs. Custom component schemas
are derived from `schema_meta`, sent as JSON once during registration, and copied
into host-owned storage. The descriptor carries the schema and packed defaults;
the host derives field positions from the schema's field order. Inspector edits
and scene serialization execute entirely in the host.
JSON is not used for gameplay reads or writes.

## Gameplay

Build the game table with `sdk.game` and export it with `sdk.exportGame`, as
shown in `sandbox-game/src/root.zig`. Every field is optional:

```zig
pub const module = sdk.game(.{
    .components = &.{ Movement, Bullet },
    .start = start, // fn (sdk.World) !void
    .update = update, // fn (sdk.World, *const sdk.Frame) !void
    .stop = stop, // fn (sdk.World) !void
});
```

`start` runs once when a play session begins, after the scene has spawned.
`update` runs every fixed simulation step. `stop` runs once before the session's
world is destroyed. An error returned from any of them is logged and ends the
session.

The library stays loaded between sessions, so module-level variables keep their
values from one Play to the next. Reset them in `start`.

### Queries

```zig
var query = try world.query(.{
    .read = &.{Movement},
    .write = &.{sdk.components.TransformComponent},
});
while (try query.each()) |row| {
    const movement = try row.read(Movement);
    var transform = try row.read(sdk.components.TransformComponent);
    transform.position.x += movement.speed * frame.seconds;
    try row.write(sdk.components.TransformComponent, transform);
}
```

Reads return values; writes explicitly commit them. A row is valid until the
next `each`. No component pointers or ECS objects cross the library boundary.
Only types in the query's write set can be written through its typed API. The
host records normal ECS change ticks.

### Creating and removing entities

```zig
const bullet = try world.spawn(.{
    sdk.components.TransformComponent{ .position = origin },
    Bullet{ .speed = 12 },
});
try world.add(bullet, Lifetime{ .seconds = 2 });
try world.remove(bullet, Lifetime);
try world.despawn(bullet);
try row.despawn(); // the entity a query is currently on
```

`spawn`, `despawn`, `add`, and `remove` are queued and applied when the current
callback returns, so they are safe inside a query loop. A spawned entity's
handle is valid immediately, but it has no components, and appears in no query
and no `get`, until then. If the callback returns an error, everything it queued
is discarded and anything it spawned is removed.

Pass typed values (`Bullet{ ... }`), not anonymous literals: the component is
identified by the value's type.

An `Entity` is valid for one play session. Never store one in a component that
is saved to a scene.

### One entity at a time

```zig
if (try world.get(target, Health)) |health| {
    try world.set(target, Health{ .points = health.points - 1 });
}
```

`get` returns `null` if the entity is gone or lacks the component. `set`
overwrites an existing component immediately and fails with
`error.ComponentNotFound` otherwise; use `add` to attach a new one.

### Input

`sdk.Frame` carries the step's `seconds`, held keys and mouse buttons
(`isKeyDown`, `isMouseDown`), edges that are true for exactly one step
(`wasKeyPressed`, `wasKeyReleased`, `wasMousePressed`, `wasMouseReleased`), and
`mouse_position`, `mouse_delta`, and `mouse_scroll`.

For mouse look, lock the cursor:

```zig
if (!frame.cursor_locked and frame.wasMousePressed(.Left)) {
    try world.setCursorLocked(true);
}
```

A locked cursor is hidden and confined to the window, and `mouse_delta`
keeps reporting movement however far the mouse travels. The request applies
after the callback returns. The host may refuse it or release the lock later
(the editor releases it on Escape, Pause, Stop, and focus loss), so read
`frame.cursor_locked` instead of assuming the request was granted.

### Logging

```zig
world.log(.info, "spawned {d} bullets", .{count});
```

Lines appear in the editor's Console. Messages longer than
`abi.max_log_message` bytes are truncated.

## Current limits

- Game components use default-initializable, fixed-size fields: bool, i32, u32,
  f32, Vec2, Vec3, Quat, asset IDs, and scene entity IDs with existing schema
  hints. Strings, containers, pointers, custom enums, and transient fields are
  not supported in registered component schemas yet.
- Queries match all declared read/write types, copy component values, and make
  one host call per read or write.
- A `SceneEntityId` field cannot yet be resolved to an `Entity`.
- `mouse_position` is in window pixels. In the editor that is the editor
  window, not the viewport.
- There is no resource API and no gamepad input.
- Native library loading supports Linux and macOS; Linux is tested. A native
  panic in game code still terminates the host process.

## API docs

Published to GitHub Pages from `main`. To view locally:

```sh
zig build docs
python3 -m http.server -d zig-out/docs   # open http://localhost:8000
```

Pages are generated from doc comments: `//!` at the top of a file is the
module's intro, `///` above a `pub` declaration documents it. Both are Markdown.
The `//!` block in `src/root.zig` is the landing page.

## Note
You do not have to build by hand to play: the editor runs `zig build` here when
you press Play. Add a Projectile Launcher component to an entity with a mesh
and press Space while playing to see gameplay spawn and despawn entities.
