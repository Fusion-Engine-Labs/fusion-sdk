const std = @import("std");
const sdk = @import("root.zig");
const abi = sdk.abi;
const wire = sdk.wire;

const Position = struct {
    x: i32 = 7,
    pub const schema_meta = sdk.scene_schema.SchemaMeta{
        .id = "11111111-1111-4111-8111-111111111111",
        .name = "test.position",
        .version = 1,
        .fields = &.{.{ .name = "x", .number = 1 }},
    };
};

const Velocity = struct {
    x: f32 = 1.5,
    pub const schema_meta = sdk.scene_schema.SchemaMeta{
        .id = "22222222-2222-4222-8222-222222222222",
        .name = "test.velocity",
        .version = 1,
        .fields = &.{.{ .name = "x", .number = 1 }},
    };
};

const MockHost = struct {
    const Op = enum { spawn, despawn, add, remove, set };

    register_status: abi.Status = .ok,
    next_status: abi.Status = .ok,
    read_status: abi.Status = .ok,
    write_status: abi.Status = .ok,
    spawn_status: abi.Status = .ok,
    get_status: abi.Status = .ok,
    set_status: abi.Status = .ok,
    resolve_ids: [2]u32 = .{ 11, 22 },
    resolve_calls: usize = 0,
    register_calls: usize = 0,
    next_calls: usize = 0,
    read_index: u32 = 999,
    write_index: u32 = 999,
    read_bytes: [4]u8 = .{ 7, 0, 0, 0 },
    written_bytes: [4]u8 = undefined,
    registered_name: bool = false,
    seen_layouts: [2]u64 = .{ 0, 0 },
    seen_sizes: [2]u32 = .{ 0, 0 },
    seen_ids: [2][16]u8 = undefined,
    ops: [8]Op = undefined,
    op_entities: [8]abi.Entity = undefined,
    op_ids: [8]u32 = @splat(0),
    op_count: usize = 0,
    log_level: ?abi.LogLevel = null,
    log_text: [64]u8 = undefined,
    log_len: usize = 0,
    cursor_request: ?bool = null,

    fn table(self: *MockHost) abi.Host {
        return .{
            .context = self,
            .register_component = register,
            .resolve = resolve,
            .next = next,
            .read = read,
            .write = write,
            .spawn = spawn,
            .despawn = despawn,
            .add = add,
            .remove = remove,
            .get = get,
            .set = set,
            .log = log,
            .set_cursor_locked = setCursorLocked,
        };
    }

    fn setCursorLocked(context: *anyopaque, locked: bool) callconv(.c) abi.Status {
        selfFrom(context).cursor_request = locked;
        return .ok;
    }

    fn selfFrom(context: *anyopaque) *MockHost {
        return @ptrCast(@alignCast(context));
    }

    fn record(self: *MockHost, op: Op, entity: abi.Entity, id: u32) void {
        self.ops[self.op_count] = op;
        self.op_entities[self.op_count] = entity;
        self.op_ids[self.op_count] = id;
        self.op_count += 1;
    }

    fn register(context: *anyopaque, bytes: abi.Bytes) callconv(.c) abi.Status {
        const self = selfFrom(context);
        self.register_calls += 1;
        self.registered_name = std.mem.indexOf(u8, bytes.slice(), "test.position") != null;
        return self.register_status;
    }

    fn resolve(context: *anyopaque, id: *const [16]u8, layout: u64, size: u32) callconv(.c) u32 {
        const self = selfFrom(context);
        const index = self.resolve_calls % 2;
        self.resolve_calls += 1;
        self.seen_layouts[index] = layout;
        self.seen_sizes[index] = size;
        self.seen_ids[index] = id.*;
        return self.resolve_ids[index];
    }

    fn next(context: *anyopaque, cursor: *abi.Cursor, entity: *abi.Entity) callconv(.c) abi.Status {
        const self = selfFrom(context);
        self.next_calls += 1;
        if (self.next_status != .ok) return self.next_status;
        if (self.next_calls > 1) return .not_found;
        cursor.row = 1;
        entity.* = @fromBackingInt(42);
        return .ok;
    }

    fn read(context: *anyopaque, _: *const abi.Cursor, index: u32, out: [*]u8, len: usize) callconv(.c) abi.Status {
        const self = selfFrom(context);
        self.read_index = index;
        if (self.read_status != .ok) return self.read_status;
        std.debug.assert(len == self.read_bytes.len);
        @memcpy(out[0..len], &self.read_bytes);
        return .ok;
    }

    fn write(context: *anyopaque, _: *const abi.Cursor, index: u32, bytes: abi.Bytes) callconv(.c) abi.Status {
        const self = selfFrom(context);
        self.write_index = index;
        std.debug.assert(bytes.len == self.written_bytes.len);
        @memcpy(&self.written_bytes, bytes.slice());
        return self.write_status;
    }

    fn spawn(context: *anyopaque, entity: *abi.Entity) callconv(.c) abi.Status {
        const self = selfFrom(context);
        if (self.spawn_status != .ok) return self.spawn_status;
        entity.* = @fromBackingInt(77);
        self.record(.spawn, entity.*, 0);
        return .ok;
    }

    fn despawn(context: *anyopaque, entity: abi.Entity) callconv(.c) abi.Status {
        selfFrom(context).record(.despawn, entity, 0);
        return .ok;
    }

    fn add(context: *anyopaque, entity: abi.Entity, id: u32, bytes: abi.Bytes) callconv(.c) abi.Status {
        const self = selfFrom(context);
        self.record(.add, entity, id);
        std.debug.assert(bytes.len == self.written_bytes.len);
        @memcpy(&self.written_bytes, bytes.slice());
        return .ok;
    }

    fn remove(context: *anyopaque, entity: abi.Entity, id: u32) callconv(.c) abi.Status {
        selfFrom(context).record(.remove, entity, id);
        return .ok;
    }

    fn get(context: *anyopaque, _: abi.Entity, _: u32, out: [*]u8, len: usize) callconv(.c) abi.Status {
        const self = selfFrom(context);
        if (self.get_status != .ok) return self.get_status;
        std.debug.assert(len == self.read_bytes.len);
        @memcpy(out[0..len], &self.read_bytes);
        return .ok;
    }

    fn set(context: *anyopaque, entity: abi.Entity, id: u32, bytes: abi.Bytes) callconv(.c) abi.Status {
        const self = selfFrom(context);
        if (self.set_status != .ok) return self.set_status;
        self.record(.set, entity, id);
        std.debug.assert(bytes.len == self.written_bytes.len);
        @memcpy(&self.written_bytes, bytes.slice());
        return .ok;
    }

    fn log(context: *anyopaque, level: abi.LogLevel, bytes: abi.Bytes) callconv(.c) void {
        const self = selfFrom(context);
        self.log_level = level;
        self.log_len = @min(bytes.len, self.log_text.len);
        @memcpy(self.log_text[0..self.log_len], bytes.slice()[0..self.log_len]);
    }

    fn logged(self: *const MockHost) []const u8 {
        return self.log_text[0..self.log_len];
    }
};

var lifecycle_calls: [2]usize = .{ 0, 0 };

fn start(_: sdk.World) !void {
    lifecycle_calls[0] += 1;
}

fn update(_: sdk.World, frame: *const sdk.Frame) !void {
    if (frame.seconds < 0) return error.BadFrame;
}

fn stop(_: sdk.World) !void {
    lifecycle_calls[1] += 1;
}

const module = sdk.game(.{
    .components = &.{Position},
    .start = start,
    .update = update,
    .stop = stop,
});
comptime {
    sdk.exportGame(&module);
}
extern fn fusion_get_game() callconv(.c) *const abi.Game;

test "World registers a JSON descriptor and reports host failure" {
    const described = comptime sdk.descriptor.describe(Position);
    try std.testing.expectEqual(wire.layout(Position), described.layout);
    try std.testing.expectEqual(@as(i32, 7), (try wire.decode(Position, described.defaults)).x);
    const empty = comptime sdk.descriptor.describe(sdk.components.ActiveCamera);
    try std.testing.expectEqual(@as(usize, 0), empty.defaults.len);
    try std.testing.expectEqual(@as(usize, 0), empty.schema.fields.len);
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };
    try world.register(Position);
    try std.testing.expectEqual(@as(usize, 1), mock.register_calls);
    try std.testing.expect(mock.registered_name);

    mock.register_status = .failed;
    try std.testing.expectError(error.HostOperationFailed, world.register(Position));
    try std.testing.expectEqual(@as(usize, 2), mock.register_calls);
}

test "query resolves every term and iterates host rows" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };
    var query = try world.query(.{ .read = &.{Position}, .write = &.{Velocity} });
    try std.testing.expectEqual(@as(usize, 2), mock.resolve_calls);
    try std.testing.expectEqual(@as(u32, 2), query.cursor.count);
    try std.testing.expectEqual(@as(u32, 11), query.cursor.ids[0]);
    try std.testing.expectEqual(@as(u32, 22), query.cursor.ids[1]);
    try std.testing.expectEqual(wire.layout(Position), mock.seen_layouts[0]);
    try std.testing.expectEqual(wire.layout(Velocity), mock.seen_layouts[1]);
    try std.testing.expectEqual(@as(u32, @intCast(wire.size(Position))), mock.seen_sizes[0]);
    try std.testing.expectEqual(@as(u32, @intCast(wire.size(Velocity))), mock.seen_sizes[1]);
    try std.testing.expectEqual(sdk.schema.deriveSchema(Position).id.uuid.bytes, mock.seen_ids[0]);
    try std.testing.expectEqual(sdk.schema.deriveSchema(Velocity).id.uuid.bytes, mock.seen_ids[1]);

    const row = (try query.each()).?;
    try std.testing.expectEqual(@as(u64, 42), @backingInt(row.entity));
    try std.testing.expectEqual(@as(i32, 7), (try row.read(Position)).x);
    try std.testing.expectEqual(@as(u32, 0), mock.read_index);
    try row.write(Velocity, .{ .x = 2.5 });
    try std.testing.expectEqual(@as(u32, 1), mock.write_index);
    try std.testing.expectEqual(@as(f32, 2.5), (try wire.decode(Velocity, &mock.written_bytes)).x);

    try row.despawn();
    try std.testing.expectEqual(MockHost.Op.despawn, mock.ops[0]);
    try std.testing.expectEqual(row.entity, mock.op_entities[0]);
    try std.testing.expect((try query.each()) == null);
}

test "query and row propagate host and wire errors" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };

    mock.resolve_ids[0] = 0;
    try std.testing.expectError(error.IncompatibleComponent, world.query(.{ .read = &.{Position} }));
    mock.resolve_ids[0] = 11;
    mock.resolve_calls = 0;

    var query = try world.query(.{ .read = &.{Position}, .write = &.{Velocity} });
    mock.next_status = .failed;
    try std.testing.expectError(error.HostOperationFailed, query.each());
    mock.next_status = .ok;
    mock.next_calls = 0;
    const row = (try query.each()).?;

    mock.read_status = .invalid_argument;
    try std.testing.expectError(error.HostOperationFailed, row.read(Position));
    mock.read_status = .ok;
    mock.write_status = .failed;
    try std.testing.expectError(error.HostOperationFailed, row.write(Velocity, .{ .x = 3 }));
}

test "spawn reserves an entity and queues one add per component" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };

    const entity = try world.spawn(.{ Position{ .x = 3 }, Velocity{ .x = 4.5 } });
    try std.testing.expectEqual(@as(u64, 77), @backingInt(entity));
    try std.testing.expectEqual(@as(usize, 3), mock.op_count);
    try std.testing.expectEqualSlices(MockHost.Op, &.{ .spawn, .add, .add }, mock.ops[0..3]);
    try std.testing.expectEqual(@as(u32, 11), mock.op_ids[1]);
    try std.testing.expectEqual(@as(u32, 22), mock.op_ids[2]);
    try std.testing.expectEqual(entity, mock.op_entities[2]);
    try std.testing.expectEqual(@as(f32, 4.5), (try wire.decode(Velocity, &mock.written_bytes)).x);

    mock.op_count = 0;
    const empty = try world.spawn(.{});
    try std.testing.expectEqual(entity, empty);
    try std.testing.expectEqual(@as(usize, 1), mock.op_count);

    mock.spawn_status = .failed;
    try std.testing.expectError(error.HostOperationFailed, world.spawn(.{Position{}}));
}

test "point access reads, overwrites and removes one entity's components" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };
    const entity: sdk.Entity = @fromBackingInt(9);

    try std.testing.expectEqual(@as(i32, 7), (try world.get(entity, Position)).?.x);
    mock.get_status = .not_found;
    try std.testing.expect((try world.get(entity, Position)) == null);
    mock.get_status = .invalid_argument;
    try std.testing.expectError(error.HostOperationFailed, world.get(entity, Position));

    try world.set(entity, Position{ .x = -2 });
    try std.testing.expectEqual(MockHost.Op.set, mock.ops[0]);
    try std.testing.expectEqual(@as(i32, -2), (try wire.decode(Position, &mock.written_bytes)).x);
    mock.set_status = .not_found;
    try std.testing.expectError(error.ComponentNotFound, world.set(entity, Position{}));

    try world.add(entity, Position{ .x = 5 });
    try world.remove(entity, Position);
    try world.despawn(entity);
    try std.testing.expectEqualSlices(MockHost.Op, &.{ .set, .add, .remove, .despawn }, mock.ops[0..mock.op_count]);
    for (mock.op_entities[0..mock.op_count]) |seen| try std.testing.expectEqual(entity, seen);
}

test "log formats into the host and truncates long messages" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };

    world.log(.warn, "score {d}", .{12});
    try std.testing.expectEqual(abi.LogLevel.warn, mock.log_level.?);
    try std.testing.expectEqualStrings("score 12", mock.logged());

    const long: [abi.max_log_message + 50]u8 = @splat('x');
    world.log(.info, "{s}", .{&long});
    try std.testing.expectEqual(abi.LogLevel.info, mock.log_level.?);
    try std.testing.expectEqual(mock.log_text.len, mock.log_len);
}

test "setCursorLocked forwards lock and release requests to the host" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };

    try world.setCursorLocked(true);
    try std.testing.expectEqual(@as(?bool, true), mock.cursor_request);
    try world.setCursorLocked(false);
    try std.testing.expectEqual(@as(?bool, false), mock.cursor_request);
}

test "game table forwards registration, lifecycle and update results" {
    try std.testing.expectEqual(&module, fusion_get_game());
    try std.testing.expectEqual(abi.version, module.version);
    try std.testing.expectEqual(@as(u32, @sizeOf(abi.Game)), module.size);

    var mock = MockHost{};
    const host = mock.table();
    try std.testing.expectEqual(abi.Status.ok, module.register_components(&host));
    try std.testing.expectEqual(@as(usize, 1), mock.register_calls);
    mock.register_status = .failed;
    try std.testing.expectEqual(abi.Status.failed, module.register_components(&host));
    try std.testing.expectEqual(abi.LogLevel.err, mock.log_level.?);
    try std.testing.expect(std.mem.endsWith(u8, mock.logged(), "HostOperationFailed"));

    lifecycle_calls = .{ 0, 0 };
    try std.testing.expectEqual(abi.Status.ok, module.start(&host));
    try std.testing.expectEqual(abi.Status.ok, module.fixed_update(&host, &.{ .seconds = 0.1 }));
    try std.testing.expectEqual(abi.Status.failed, module.fixed_update(&host, &.{ .seconds = -1 }));
    try std.testing.expectEqualStrings("game update: BadFrame", mock.logged());
    try std.testing.expectEqual(abi.Status.ok, module.stop(&host));
    try std.testing.expectEqual([2]usize{ 1, 1 }, lifecycle_calls);
}

test "an empty game spec still produces a complete table" {
    const empty = comptime sdk.game(.{});
    var mock = MockHost{};
    const host = mock.table();
    try std.testing.expectEqual(abi.Status.ok, empty.register_components(&host));
    try std.testing.expectEqual(abi.Status.ok, empty.start(&host));
    try std.testing.expectEqual(abi.Status.ok, empty.fixed_update(&host, &.{}));
    try std.testing.expectEqual(abi.Status.ok, empty.stop(&host));
    try std.testing.expectEqual(@as(usize, 0), mock.register_calls);
}

/// Wide enough, with long and similar names, to exceed Zig's default
/// 1000-branch comptime quota during schema derivation.
const WideSettings = struct {
    movement_speed_forward: f32 = 1,
    movement_speed_backward: f32 = 2,
    movement_speed_sideways: f32 = 3,
    movement_acceleration_ground: f32 = 4,
    movement_acceleration_air: f32 = 5,
    movement_jump_velocity: f32 = 6,
    movement_gravity_scale: f32 = 7,
    movement_step_height: f32 = 8,
    camera_eye_height: f32 = 9,
    camera_look_sensitivity: f32 = 10,
    camera_turn_speed: f32 = 11,
    camera_head_bob_amount: f32 = 12,
    camera_head_bob_speed: f32 = 13,
    camera_field_of_view_boost: f32 = 14,
    weapon_fire_rate: f32 = 15,
    weapon_projectile_speed: f32 = 16,
    weapon_projectile_lifetime: f32 = 17,
    weapon_projectile_gravity: f32 = 18,
    weapon_projectile_radius: f32 = 19,
    weapon_damage: f32 = 20,
    weapon_recoil: f32 = 21,
    weapon_muzzle_offset: sdk.Vec3 = sdk.Vec3.new(0, 0, -1),
    weapon_automatic: bool = true,
    weapon_magazine_size: u32 = 30,

    pub const schema_meta = sdk.scene_schema.SchemaMeta{
        .id = "44444444-4444-4444-8444-444444444444",
        .name = "test.wide_settings",
        .version = 1,
        .fields = &.{
            .{ .name = "movement_speed_forward", .number = 1 },
            .{ .name = "movement_speed_backward", .number = 2 },
            .{ .name = "movement_speed_sideways", .number = 3 },
            .{ .name = "movement_acceleration_ground", .number = 4 },
            .{ .name = "movement_acceleration_air", .number = 5 },
            .{ .name = "movement_jump_velocity", .number = 6 },
            .{ .name = "movement_gravity_scale", .number = 7 },
            .{ .name = "movement_step_height", .number = 8 },
            .{ .name = "camera_eye_height", .number = 9 },
            .{ .name = "camera_look_sensitivity", .number = 10 },
            .{ .name = "camera_turn_speed", .number = 11 },
            .{ .name = "camera_head_bob_amount", .number = 12 },
            .{ .name = "camera_head_bob_speed", .number = 13 },
            .{ .name = "camera_field_of_view_boost", .number = 14 },
            .{ .name = "weapon_fire_rate", .number = 15 },
            .{ .name = "weapon_projectile_speed", .number = 16 },
            .{ .name = "weapon_projectile_lifetime", .number = 17 },
            .{ .name = "weapon_projectile_gravity", .number = 18 },
            .{ .name = "weapon_projectile_radius", .number = 19 },
            .{ .name = "weapon_damage", .number = 20 },
            .{ .name = "weapon_recoil", .number = 21 },
            .{ .name = "weapon_muzzle_offset", .number = 22 },
            .{ .name = "weapon_automatic", .number = 23 },
            .{ .name = "weapon_magazine_size", .number = 24 },
        },
    };
};

test "a component with many fields registers, resolves, and round-trips" {
    var mock = MockHost{};
    const host = mock.table();
    const world = sdk.World{ .host = &host };

    try world.register(WideSettings);
    try std.testing.expect(mock.registered_name or mock.register_calls == 1);

    var query = try world.query(.{ .read = &.{WideSettings} });
    _ = &query;
    try std.testing.expectEqual(@as(usize, 1), mock.resolve_calls);

    const described = comptime sdk.descriptor.describe(WideSettings);
    try std.testing.expectEqual(@as(usize, 24), described.schema.fields.len);
    try std.testing.expectEqualStrings("weapon_magazine_size", described.schema.fields[23].name);
    try std.testing.expectEqual(@as(u32, 30), described.schema.fields[23].default_value.u32);

    const original: WideSettings = .{ .weapon_damage = 99, .weapon_automatic = false };
    var bytes: [wire.size(WideSettings)]u8 = undefined;
    wire.encode(WideSettings, original, &bytes);
    const decoded = try wire.decode(WideSettings, &bytes);
    try std.testing.expectEqual(@as(f32, 99), decoded.weapon_damage);
    try std.testing.expect(!decoded.weapon_automatic);
}
