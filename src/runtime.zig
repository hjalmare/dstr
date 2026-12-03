const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

pub const DestructError = error{
    anon_ref,
    unknown_ref,
    unknown_function,
    coercion_failed,
    missing_input,
    space_in_interpolation,
    ref_non_alpha,
    exec_arg_error,
    invocation_error,
    unexpected_char,
    OutOfMemory,
    InvalidCharacter,
    Overflow,
    undefined,
    StreamClosed,
    file_not_found,
    file_too_long,
};

pub const FileCache = struct {
    map: std.StringHashMap([]const u8),
    allocator: Allocator,
    bytes: usize = 0,
    max_bytes: usize = 256 * 1024 * 1024,

    pub fn init(allocator: Allocator) FileCache {
        return .{ .map = std.StringHashMap([]const u8).init(allocator), .allocator = allocator };
    }

    pub fn deinit(self: *FileCache) void {
        var keys = self.map.keyIterator();
        while (keys.next()) |key| self.allocator.free(key.*);
        var values = self.map.valueIterator();
        while (values.next()) |value| self.allocator.free(value.*);
        self.map.deinit();
    }

    pub fn get(self: *FileCache, path: []const u8) ?[]const u8 {
        return self.map.get(path);
    }

    /// Caches `data` under `path` when it fits in the cache. Returns `true` when
    /// the data was cached. The caller keeps ownership of `data` either way.
    pub fn put(self: *FileCache, path: []const u8, data: []const u8) !bool {
        if (self.bytes + data.len > self.max_bytes) return false;

        const key = try self.allocator.dupe(u8, path);
        errdefer self.allocator.free(key);
        const value = try self.allocator.dupe(u8, data);
        errdefer self.allocator.free(value);
        try self.map.put(key, value);
        self.bytes += data.len;
        return true;
    }
};

pub const Context = struct {
    io: std.Io,
    environ_map: *const std.process.Environ.Map,
    file_cache: *FileCache,
};

pub const PrimitiveValueType = enum { chars, int, bool };
pub const PrimitiveValue = union(PrimitiveValueType) {
    chars: []const u8,
    int: i64,
    bool: bool,

    pub fn toInt(self: PrimitiveValue) !i64 {
        return switch (self) {
            .chars => try std.fmt.parseInt(i64, self.chars, 10),
            .int => self.int,
            .bool => DestructError.coercion_failed,
        };
    }

    pub fn toChars(self: PrimitiveValue, allocator: Allocator) ![]const u8 {
        return switch (self) {
            .chars => self.chars,
            .int => try std.fmt.allocPrint(allocator, "{d}", .{self.int}),
            .bool => if (self.bool) "true" else "false",
        };
    }
    pub fn toBool(self: PrimitiveValue) bool {
        return switch (self) {
            .chars => self.chars.len > 0,
            .int => self.int > 0,
            .bool => self.bool,
        };
    }
};

pub const AstNodeType = enum { ref, fun, chars, int, scopeDefs };
pub const AstNode = union(AstNodeType) {
    ref: []const u8,
    fun: AstFun,
    chars: []const u8,
    int: i64,
    scopeDefs: []const ScopeDef,

    pub fn print(self: AstNode, allocator: Allocator, prefix: *ArrayList(u8)) !void {
        switch (self) {
            .ref => std.debug.print("{s}(ref {s})", .{ prefix.items, self.ref }),
            .chars => std.debug.print("{s}(chars '{s}')", .{ prefix.items, self.chars }),
            .int => std.debug.print("{s}(int {any})", .{ prefix.items, self.int }),
            .fun => try self.fun.print(allocator, prefix),
            .scopeDefs => std.debug.print("(scopeDefs)", .{}),
        }
    }
};

pub const BuiltinFn = *const fn (*const Context, Allocator, []const RefMap, [][]const u8, []const AstNode) DestructError!PrimitiveValue;

pub const ScopeDef = struct {
    sym: []const u8,
    node: AstNode,
};

pub const AstFun = struct {
    name: []const u8,
    args: []const AstNode,
    impl: BuiltinFn,

    pub fn print(self: AstFun, allocator: Allocator, prefix: *ArrayList(u8)) DestructError!void {
        std.debug.print("{s}(fun {s}\n", .{ prefix.items, self.name });
        try prefix.append(allocator, '\t');
        for (self.args) |arg| {
            try arg.print(allocator, prefix);
            std.debug.print("\n", .{});
        }
        _ = prefix.pop();
        std.debug.print("{s})", .{prefix.items});
    }
};

pub const SegmentType = enum { chars, ref };
pub const SegmentNode = union(SegmentType) {
    chars: []const u8,
    ref: []const u8,
};

pub const InputParserType = enum { positional, segments };
pub const InputParser = union(InputParserType) {
    positional: [][]const u8,
    segments: []const SegmentNode,
};

pub const RefMap = struct {
    name: []const u8,
    offset: i32,
};
// Executor enginge, recursively resolve values
// ====================================================================================

pub fn resolveCharsValue(ctx: *const Context, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, node: AstNode) ![]const u8 {
    var ret = try resolvePrimitiveValue(ctx, allocator, refMap, line, node);
    return ret.toChars(allocator);
}

pub fn resolvePrimitiveValue(ctx: *const Context, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, node: AstNode) !PrimitiveValue {
    return switch (node) {
        .chars => PrimitiveValue{ .chars = node.chars },
        .ref => PrimitiveValue{ .chars = try resolveRef(refMap, line, node.ref) },
        .fun => node.fun.impl(ctx, allocator, refMap, line, node.fun.args),
        .int => PrimitiveValue{ .int = node.int },
        .scopeDefs => DestructError.unknown_function,
    };
}

fn resolveRef(refMap: []const RefMap, line: [][]const u8, ref: []const u8) ![]const u8 {
    var offset: ?i32 = null;

    for (refMap) |r| {
        if (std.mem.eql(u8, ref, r.name)) {
            offset = r.offset;
            break;
        }
    }

    if (offset) |o| {
        if (o < 0) {
            const no: i32 = @as(i32, @intCast(line.len)) + o;
            return if (no >= 0) line[@intCast(no)] else DestructError.missing_input;
        } else if (o >= line.len) {
            return DestructError.missing_input;
        } else {
            return line[@intCast(o)];
        }
    } else {
        //We didnt find the ref
        std.debug.print("Unknown ref: {s}\n", .{ref});
        return DestructError.unknown_ref;
    }
}
