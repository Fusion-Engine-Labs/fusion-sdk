//! Fusion SDK: write gameplay code as a native library the Fusion engine loads.
//!
//! A game is a set of callbacks plus the component types it owns:
//!
//! ```zig
//! const sdk = @import("fusion_sdk");
//!
//! const Movement = struct {
//!     speed: f32 = 1,
//!
//!     pub const schema_meta = sdk.scene_schema.SchemaMeta{
//!         .id = "0f6d3a52-1c1e-4c8e-9a51-2b7f0d6e4a10", // any fixed UUID
//!         .name = "my_game.movement",
//!         .version = 1,
//!         .fields = &.{.{ .name = "speed", .number = 1 }},
//!     };
//! };
//!
//! const module = sdk.game(.{
//!     .components = &.{Movement},
//!     .update = update,
//! });
//! comptime {
//!     sdk.exportGame(&module);
//! }
//!
//! fn update(world: sdk.World, frame: *const sdk.Frame) !void {
//!     var query = try world.query(.{
//!         .read = &.{Movement},
//!         .write = &.{sdk.components.TransformComponent},
//!     });
//!     while (try query.each()) |row| {
//!         const movement = try row.read(Movement);
//!         var transform = try row.read(sdk.components.TransformComponent);
//!         transform.position.x += movement.speed * frame.seconds;
//!         try row.write(sdk.components.TransformComponent, transform);
//!     }
//! }
//! ```
//!
//! Start with `game`, `World`, and `Query`. The other modules describe the
//! host boundary and are rarely needed directly.

const std = @import("std");

/// Component descriptors sent to the host at registration.
pub const descriptor = @import("descriptor.zig");
/// Built-in engine components.
pub const components = @import("components.zig");
/// Editor/serialization schemas derived from `schema_meta`.
pub const schema = @import("schema.zig");
/// Byte encoding used to copy components across the boundary.
pub const wire = @import("wire.zig");
/// Vectors, matrices, and quaternions.
pub const math = @import("math.zig");
/// C ABI shared by the host and the game library.
pub const abi = @import("abi.zig");

/// Keyboard key codes.
pub const Key = @import("key.zig").Key;
/// Mouse button codes.
pub const MouseButton = @import("mouse.zig").MouseButton;
/// Per-tick input passed to `update`.
pub const Frame = abi.Frame;
/// A host entity handle, valid for the current play session only.
pub const Entity = abi.Entity;
pub const Vec3 = math.Vec3;
pub const Quat = math.Quat;

/// Types needed to declare a component's `schema_meta`.
pub const scene_schema = struct {
    pub const SchemaMeta = @import("zimp").scene.SchemaMeta;
};

/// Access to the host's ECS during a callback. Only valid for that callback.
pub const World = struct {
    host: *const abi.Host,

    /// Registers component `T` with the host. `game` calls this for you.
    pub fn register(self: World, comptime T: type) !void {
        const json = try std.json.Stringify.valueAlloc(std.heap.page_allocator, descriptor.describe(T), .{});
        defer std.heap.page_allocator.free(json);

        try check(self.host.register_component(self.host.context, abi.Bytes.from(json)));
    }

    fn resolve(self: World, comptime T: type) !u32 {
        const desc = comptime schema.deriveSchema(T);

        const id = self.host.resolve(self.host.context, &desc.id.uuid.bytes, wire.layout(T), comptime wire.size(T));
        if (id == 0) {
            return error.IncompatibleComponent;
        }
        return id;
    }

    /// Starts a query over every entity that has all `spec` components.
    /// Fails with `error.IncompatibleComponent` if the host's copy of a
    /// component has a different layout.
    pub fn query(self: World, comptime spec: QuerySpec) !Query(spec) {
        const types = spec.read ++ spec.write;
        var q: Query(spec) = .{
            .world = self,
            .cursor = .{ .count = types.len, .ids = @splat(0) },
        };

        inline for (types, 0..) |T, i| {
            q.cursor.ids[i] = try self.resolve(T);
        }
        return q;
    }

    /// Creates an entity carrying `values`, a tuple of component values such
    /// as `.{ TransformComponent{}, Bullet{ .speed = 4 } }`.
    ///
    /// The handle is valid immediately, but the entity only gains its
    /// components, and so only shows up in queries and `get`, after the
    /// current callback returns.
    pub fn spawn(self: World, values: anytype) !Entity {
        var entity: Entity = .none;
        try check(self.host.spawn(self.host.context, &entity));

        inline for (@typeInfo(@TypeOf(values)).@"struct".field_names) |name| {
            try self.add(entity, @field(values, name));
        }
        return entity;
    }

    /// Removes `entity` after the current callback returns. Safe to call
    /// while iterating a query, and a no-op if the entity is already gone.
    pub fn despawn(self: World, entity: Entity) !void {
        try check(self.host.despawn(self.host.context, entity));
    }

    /// Adds `value` to `entity`, or overwrites the component if it already
    /// has one, after the current callback returns.
    pub fn add(self: World, entity: Entity, value: anytype) !void {
        const T = @TypeOf(value);
        var bytes: [wire.size(T)]u8 = undefined;
        wire.encode(T, value, &bytes);
        try check(self.host.add(self.host.context, entity, try self.resolve(T), abi.Bytes.from(&bytes)));
    }

    /// Removes component `T` from `entity` after the current callback returns.
    pub fn remove(self: World, entity: Entity, comptime T: type) !void {
        try check(self.host.remove(self.host.context, entity, try self.resolve(T)));
    }

    /// Returns a copy of `entity`'s `T`, or `null` if the entity is gone or
    /// has no `T`.
    pub fn get(self: World, entity: Entity, comptime T: type) !?T {
        var bytes: [wire.size(T)]u8 = undefined;
        const status = self.host.get(self.host.context, entity, try self.resolve(T), &bytes, bytes.len);
        if (status == .not_found) {
            return null;
        }

        try check(status);
        return try wire.decode(T, &bytes);
    }

    /// Overwrites `entity`'s existing component immediately. Fails with
    /// `error.ComponentNotFound` if the entity is gone or lacks the
    /// component; use `add` to attach a new one.
    pub fn set(self: World, entity: Entity, value: anytype) !void {
        const T = @TypeOf(value);
        var bytes: [wire.size(T)]u8 = undefined;
        wire.encode(T, value, &bytes);
        const status = self.host.set(self.host.context, entity, try self.resolve(T), abi.Bytes.from(&bytes));
        if (status == .not_found) {
            return error.ComponentNotFound;
        }
        try check(status);
    }

    /// Asks the host to lock the cursor for mouse look, or to release it. A
    /// locked cursor is hidden and confined to the window, and
    /// `Frame.mouse_delta` keeps reporting movement however far it goes.
    ///
    /// Takes effect after the current callback returns. The host may refuse
    /// or release the lock at any time (the editor releases it on Escape,
    /// Pause, Stop, and focus loss), so read `Frame.cursor_locked` rather
    /// than assuming a request was granted.
    pub fn setCursorLocked(self: World, locked: bool) !void {
        try check(self.host.set_cursor_locked(self.host.context, locked));
    }

    /// Writes a formatted line to the host log, which the editor shows in
    /// its Console. Messages longer than `abi.max_log_message` are truncated.
    pub fn log(self: World, level: abi.LogLevel, comptime format: []const u8, args: anytype) void {
        var buffer: [abi.max_log_message]u8 = undefined;
        var writer: std.Io.Writer = .fixed(&buffer);
        writer.print(format, args) catch {};
        self.host.log(self.host.context, level, abi.Bytes.from(writer.buffered()));
    }
};

/// Components a query reads and writes. Entities must have all of them.
pub const QuerySpec = struct {
    /// Readable components.
    read: []const type = &.{},
    /// Readable and writable components.
    write: []const type = &.{},
};

/// An iterator over matching entities. Create one with `World.query`.
pub fn Query(comptime spec: QuerySpec) type {
    const types = spec.read ++ spec.write;
    if (types.len == 0 or types.len > abi.max_query_terms) {
        @compileError(std.fmt.comptimePrint("query needs 1..{d} component types", .{abi.max_query_terms}));
    }

    return struct {
        world: World,
        cursor: abi.Cursor,

        /// Advances to the next matching entity, or returns `null` when done.
        /// The previous `Row` becomes invalid.
        pub fn each(self: *@This()) !?Row {
            var entity: Entity = .none;
            const result = self.world.host.next(self.world.host.context, &self.cursor, &entity);
            if (result == .not_found) {
                return null;
            }

            try check(result);
            return .{ .query = self, .entity = entity };
        }

        fn index(comptime T: type) usize {
            inline for (types, 0..) |Type, i| {
                if (Type == T) return i;
            }
            @compileError("component is not in the query");
        }

        /// One matching entity. Valid until the next `each`.
        pub const Row = struct {
            query: *Query(spec),
            /// Host entity handle.
            entity: Entity,

            /// Returns a copy of component `T`. Changes need `write` to take effect.
            pub fn read(self: Row, comptime T: type) !T {
                var bytes: [wire.size(T)]u8 = undefined;
                const host = self.query.world.host;
                try check(host.read(host.context, &self.query.cursor, comptime index(T), &bytes, bytes.len));

                return wire.decode(T, &bytes);
            }

            /// Stores `value` as this entity's `T`. `T` must be in `spec.write`.
            pub fn write(self: Row, comptime T: type, value: T) !void {
                comptime for (spec.write) |Type| {
                    if (Type == T) break;
                } else @compileError("component is not writable in this query");

                var bytes: [wire.size(T)]u8 = undefined;
                wire.encode(T, value, &bytes);
                const host = self.query.world.host;
                try check(host.write(host.context, &self.query.cursor, comptime index(T), abi.Bytes.from(&bytes)));
            }

            /// Removes this entity after the current callback returns. The
            /// query keeps iterating normally.
            pub fn despawn(self: Row) !void {
                try self.query.world.despawn(self.entity);
            }
        };
    };
}

fn check(status: abi.Status) !void {
    if (status != .ok) {
        return error.HostOperationFailed;
    }
}

/// What a game is made of. Every field is optional.
pub const GameSpec = struct {
    /// Component types the game owns. Built-in components need no entry.
    components: []const type = &.{},
    /// Runs once when a play session begins, after the scene has spawned.
    /// The library stays loaded between sessions, so reset any globals here.
    start: ?fn (World) anyerror!void = null,
    /// Runs every fixed simulation step.
    update: ?fn (World, *const Frame) anyerror!void = null,
    /// Runs once when a play session ends, before its world is destroyed.
    stop: ?fn (World) anyerror!void = null,
};

/// Builds the game table from `spec`. An error returned by a callback is
/// logged to the host and reported as a failure, which ends the play session.
pub fn game(comptime spec: GameSpec) abi.Game {
    const Impl = struct {
        fn register(host: *const abi.Host) callconv(.c) abi.Status {
            const world: World = .{ .host = host };
            inline for (spec.components) |T| world.register(T) catch |err| {
                world.log(.err, "registering {s}: {s}", .{ @typeName(T), @errorName(err) });
                return .failed;
            };
            return .ok;
        }

        fn start(host: *const abi.Host) callconv(.c) abi.Status {
            const world: World = .{ .host = host };
            if (spec.start) |callback| callback(world) catch |err| {
                world.log(.err, "game start: {s}", .{@errorName(err)});
                return .failed;
            };
            return .ok;
        }

        fn tick(host: *const abi.Host, frame: *const Frame) callconv(.c) abi.Status {
            const world: World = .{ .host = host };
            if (spec.update) |callback| callback(world, frame) catch |err| {
                world.log(.err, "game update: {s}", .{@errorName(err)});
                return .failed;
            };
            return .ok;
        }

        fn stop(host: *const abi.Host) callconv(.c) abi.Status {
            const world: World = .{ .host = host };
            if (spec.stop) |callback| callback(world) catch |err| {
                world.log(.err, "game stop: {s}", .{@errorName(err)});
                return .failed;
            };
            return .ok;
        }
    };
    return .{
        .register_components = Impl.register,
        .start = Impl.start,
        .fixed_update = Impl.tick,
        .stop = Impl.stop,
    };
}

/// Exports `module` as the library entry point. Call from a `comptime` block.
pub fn exportGame(comptime module: *const abi.Game) void {
    const Entry = struct {
        fn get() callconv(.c) *const abi.Game {
            return module;
        }
    };
    @export(&Entry.get, .{ .name = abi.entry_symbol });
}

test {
    refAllDeclsRecursive(@This());
    inline for (.{ descriptor, components, schema, wire, math, abi, @import("key.zig"), @import("mouse.zig") }) |file| {
        refAllDeclsRecursive(file);
    }
    _ = @import("root_test.zig");
}

/// Like `std.testing.refAllDecls`, but also descends into container types
/// declared inside `T`. Aliases to types defined elsewhere (dependencies,
/// sibling files) are referenced but not descended into.
fn refAllDeclsRecursive(comptime T: type) void {
    if (!@import("builtin").is_test) return;
    inline for (comptime std.meta.declarations(T)) |decl| {
        const value = @field(T, decl);
        if (@TypeOf(value) == type) {
            switch (@typeInfo(value)) {
                .@"struct", .@"enum", .@"union", .@"opaque" => {
                    const prefix = @typeName(T) ++ ".";
                    if (comptime std.mem.startsWith(u8, @typeName(value), prefix)) {
                        refAllDeclsRecursive(value);
                    }
                },
                else => {},
            }
        }
        _ = &value;
    }
}
