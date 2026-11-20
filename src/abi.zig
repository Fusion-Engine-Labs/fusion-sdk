//! The C ABI between the host engine and a game library.
//!
//! The game exports `entry_symbol`, which returns its `Game` table. The host
//! calls into that table and passes a `Host` table back for ECS access.
//! Pointers passed to a callback are only valid during that callback.

const Key = @import("key.zig").Key;
const MouseButton = @import("mouse.zig").MouseButton;

/// Bumped on any breaking ABI change. The host rejects mismatched games.
pub const version: u32 = 5;
/// Largest encoded component, in bytes.
pub const max_component_size = 4096;
/// Largest registration descriptor, in bytes.
pub const max_descriptor_size = 64 * 1024;
/// Most components a single query can name.
pub const max_query_terms = 16;
/// Longest message `Host.log` keeps, in bytes. Longer messages are truncated.
pub const max_log_message = 1024;

/// Length of `Frame.keys`.
pub const key_count = @backingInt(Key.Menu) + 1;
/// Length of `Frame.mouse_buttons`.
pub const mouse_button_count = @backingInt(MouseButton.Button7) + 1;

/// Result of every host and game callback.
pub const Status = enum(u32) {
    ok,
    failed,
    incompatible,
    invalid_argument,
    /// Also means "no more rows" from `Host.next`, and "entity is dead or
    /// lacks the component" from `Host.get` and `Host.set`.
    not_found,
};

/// A host entity handle. Only valid for the play session that issued it;
/// never store one in a component that is saved to a scene.
pub const Entity = enum(u64) {
    none = 0,
    _,
};

/// Severity of a `Host.log` message. Hosts treat unknown values as `info`.
pub const LogLevel = enum(u32) {
    err,
    warn,
    info,
    debug,
    _,
};

/// A borrowed byte slice that can cross the C ABI.
pub const Bytes = extern struct {
    ptr: [*]const u8,
    len: usize,
    pub fn from(bytes: []const u8) Bytes {
        return .{ .ptr = bytes.ptr, .len = bytes.len };
    }

    pub fn slice(self: Bytes) []const u8 {
        return self.ptr[0..self.len];
    }
};

/// Query state owned by the game and advanced by the host. `read` and `write`
/// address the row most recently returned by `next`.
pub const Cursor = extern struct {
    count: u32,
    ids: [max_query_terms]u32,
    archetype: u32 = 0,
    chunk: u32 = 0,
    /// One past the row most recently returned by `next`.
    row: u32 = 0,
    /// Host cache for the current archetype: each term's column and change-tick slot.
    columns: [max_query_terms]u32 = @splat(0),
    ticks: [max_query_terms]u32 = @splat(0),
};

/// Input for one fixed update.
pub const Frame = extern struct {
    /// Simulation time step, in seconds.
    seconds: f32 = 0,
    /// Cursor position in window pixels, origin top-left.
    mouse_position: [2]f32 = .{ 0, 0 },
    /// Cursor movement since the previous fixed update.
    mouse_delta: [2]f32 = .{ 0, 0 },
    /// Scroll wheel movement since the previous fixed update.
    mouse_scroll: [2]f32 = .{ 0, 0 },
    /// True while the cursor is hidden and locked to the window, so
    /// `mouse_delta` is unbounded movement suitable for mouse look. See
    /// `Host.set_cursor_locked`.
    cursor_locked: bool = false,
    /// Nonzero while held, indexed by `Key` value. Prefer `isKeyDown`.
    keys: [key_count]u8 = @splat(0),
    /// Nonzero on the update a key went down. Prefer `wasKeyPressed`.
    keys_pressed: [key_count]u8 = @splat(0),
    /// Nonzero on the update a key went up. Prefer `wasKeyReleased`.
    keys_released: [key_count]u8 = @splat(0),
    /// Nonzero while held, indexed by `MouseButton` value. Prefer `isMouseDown`.
    mouse_buttons: [mouse_button_count]u8 = @splat(0),
    /// Nonzero on the update a button went down. Prefer `wasMousePressed`.
    mouse_pressed: [mouse_button_count]u8 = @splat(0),
    /// Nonzero on the update a button went up. Prefer `wasMouseReleased`.
    mouse_released: [mouse_button_count]u8 = @splat(0),

    /// True while `key` is held.
    pub fn isKeyDown(self: *const Frame, key: Key) bool {
        return self.keys[@backingInt(key)] != 0;
    }

    /// True only on the update `key` went down.
    pub fn wasKeyPressed(self: *const Frame, key: Key) bool {
        return self.keys_pressed[@backingInt(key)] != 0;
    }

    /// True only on the update `key` went up.
    pub fn wasKeyReleased(self: *const Frame, key: Key) bool {
        return self.keys_released[@backingInt(key)] != 0;
    }

    /// True while `button` is held.
    pub fn isMouseDown(self: *const Frame, button: MouseButton) bool {
        return self.mouse_buttons[@backingInt(button)] != 0;
    }

    /// True only on the update `button` went down.
    pub fn wasMousePressed(self: *const Frame, button: MouseButton) bool {
        return self.mouse_pressed[@backingInt(button)] != 0;
    }

    /// True only on the update `button` went up.
    pub fn wasMouseReleased(self: *const Frame, button: MouseButton) bool {
        return self.mouse_released[@backingInt(button)] != 0;
    }
};

/// Functions the host provides to the game. `World` wraps these.
pub const Host = extern struct {
    context: *anyopaque,
    register_component: *const fn (*anyopaque, Bytes) callconv(.c) Status,
    resolve: *const fn (*anyopaque, *const [16]u8, u64, u32) callconv(.c) u32,
    next: *const fn (*anyopaque, *Cursor, *Entity) callconv(.c) Status,
    read: *const fn (*anyopaque, *const Cursor, u32, [*]u8, usize) callconv(.c) Status,
    write: *const fn (*anyopaque, *const Cursor, u32, Bytes) callconv(.c) Status,
    /// Reserves an entity. It has no components, and matches no query, until
    /// the current callback returns and its queued `add` calls are applied.
    spawn: *const fn (*anyopaque, *Entity) callconv(.c) Status,
    /// Queues the entity for removal when the current callback returns.
    despawn: *const fn (*anyopaque, Entity) callconv(.c) Status,
    /// Queues adding (or overwriting) a component when the current callback returns.
    add: *const fn (*anyopaque, Entity, u32, Bytes) callconv(.c) Status,
    /// Queues removing a component when the current callback returns.
    remove: *const fn (*anyopaque, Entity, u32) callconv(.c) Status,
    /// Copies one entity's component out immediately.
    get: *const fn (*anyopaque, Entity, u32, [*]u8, usize) callconv(.c) Status,
    /// Overwrites one entity's existing component immediately.
    set: *const fn (*anyopaque, Entity, u32, Bytes) callconv(.c) Status,
    /// Writes a line to the host log (the editor console).
    log: *const fn (*anyopaque, LogLevel, Bytes) callconv(.c) void,
    /// Asks the host to lock (hide and capture) or release the cursor. The
    /// host applies it after the callback returns and may refuse or undo it at
    /// any time; `Frame.cursor_locked` reports the state actually in effect.
    set_cursor_locked: *const fn (*anyopaque, bool) callconv(.c) Status,
};

/// Functions the game provides to the host. Build one with `game`.
pub const Game = extern struct {
    version: u32 = version,
    size: u32 = @sizeOf(Game),
    /// Called once per world after load, before any other callback.
    register_components: *const fn (*const Host) callconv(.c) Status,
    /// Called once when a play session begins, after its scene has spawned.
    start: *const fn (*const Host) callconv(.c) Status,
    /// Called every fixed simulation step.
    fixed_update: *const fn (*const Host, *const Frame) callconv(.c) Status,
    /// Called once when a play session ends, before its world is destroyed.
    stop: *const fn (*const Host) callconv(.c) Status,
};

/// Name of the exported function returning the `Game` table.
pub const entry_symbol = "fusion_get_game";
/// Type of the `entry_symbol` function.
pub const GetGame = *const fn () callconv(.c) *const Game;

test "ABI bytes cursor and input preserve their contract" {
    const std = @import("std");
    const raw = "host bytes";
    try std.testing.expectEqualStrings(raw, Bytes.from(raw).slice());

    const cursor = Cursor{ .count = 1, .ids = @splat(0) };
    try std.testing.expectEqual(@as(u32, 0), cursor.row);
    try std.testing.expectEqual(@as(u32, 0), cursor.columns[0]);
    try std.testing.expectEqual(@as(u32, 0), cursor.ticks[0]);

    var frame = Frame{};
    try std.testing.expect(!frame.isKeyDown(.Space));
    frame.keys[@backingInt(Key.Space)] = 2;
    try std.testing.expect(frame.isKeyDown(.Space));
    try std.testing.expect(!frame.wasKeyPressed(.Space));
    frame.keys_pressed[@backingInt(Key.Space)] = 1;
    try std.testing.expect(frame.wasKeyPressed(.Space));
    try std.testing.expect(!frame.wasKeyReleased(.Space));
    frame.keys_released[@backingInt(Key.Space)] = 1;
    try std.testing.expect(frame.wasKeyReleased(.Space));

    try std.testing.expect(!frame.isMouseDown(.Right));
    frame.mouse_buttons[@backingInt(MouseButton.Right)] = 1;
    frame.mouse_pressed[@backingInt(MouseButton.Right)] = 1;
    try std.testing.expect(frame.isMouseDown(.Right));
    try std.testing.expect(frame.wasMousePressed(.Right));
    try std.testing.expect(!frame.wasMouseReleased(.Right));
    try std.testing.expect(!frame.isMouseDown(.Left));
    try std.testing.expect(!frame.cursor_locked);

    try std.testing.expectEqual(Key.Space, Key.fromGLFW(32));
    try std.testing.expectEqual(Key.Unknown, Key.fromGLFW(-1));
    try std.testing.expectEqual(Key.Unknown, Key.fromGLFW(33));
    try std.testing.expectEqual(Key.Menu, Key.fromGLFW(348));
    try std.testing.expectEqual(@as(usize, 349), key_count);
    try std.testing.expectEqual(@as(usize, 8), mouse_button_count);
    try std.testing.expectEqual(@as(u64, 0), @backingInt(Entity.none));
}
