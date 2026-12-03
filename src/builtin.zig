const std = @import("std");
const runtime = @import("runtime.zig");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const AstNode = runtime.AstNode;
const DestructError = runtime.DestructError;
const RefMap = runtime.RefMap;
const resolvePrimitiveValue = runtime.resolvePrimitiveValue;
const resolveCharsValue = runtime.resolveCharsValue;
const BuiltinFn = runtime.BuiltinFn;
const PrimitiveValue = runtime.PrimitiveValue;
const PrimitiveValueType = runtime.PrimitiveValueType;

const debug = false;

pub const Builtin = struct {
    name: []const u8,
    impl: BuiltinFn,
};

const builtins = [_]Builtin{
    // Invoke ops
    Builtin{ .name = "cmd", .impl = builtinCmd },
    Builtin{ .name = "pipe", .impl = builtinPipeCmd },
    // String ops
    Builtin{ .name = "upper", .impl = builtinUpper },
    Builtin{ .name = "lower", .impl = builtinLower },
    Builtin{ .name = "first", .impl = builtinFirst },
    Builtin{ .name = "slice", .impl = builtinSlice },
    Builtin{ .name = "index", .impl = builtinIndex },
    Builtin{ .name = "rpad", .impl = builtinRPad },
    Builtin{ .name = "lpad", .impl = builtinLPad },
    Builtin{ .name = "replace", .impl = builtinReplace },
    Builtin{ .name = "repeat", .impl = builtinRepeat },
    Builtin{ .name = "trim", .impl = builtinTrim },
    Builtin{ .name = "length", .impl = builtinLength },
    Builtin{ .name = "str", .impl = builtinStr },
    // Numeric ops
    Builtin{ .name = "sum", .impl = builtinSum },
    // Comparators
    Builtin{ .name = "eq", .impl = builtinEq },
    Builtin{ .name = "startsWith", .impl = builtinStartsWith },
    Builtin{ .name = "endsWith", .impl = builtinEndsWith },
    Builtin{ .name = "contains", .impl = builtinContains },
    Builtin{ .name = "gt", .impl = builtinGt },
    Builtin{ .name = "lt", .impl = builtinLt },
    Builtin{ .name = "if", .impl = builtinIf },
    Builtin{ .name = "not", .impl = builtinNot },
    Builtin{ .name = "and", .impl = builtinAnd },
    Builtin{ .name = "or", .impl = builtinOr },
    // List operators
    Builtin{ .name = "max", .impl = builtinMax },
    Builtin{ .name = "min", .impl = builtinMin },
};

// Actual builtins
// ===================================================================================
pub fn resolveBuiltin(name: []const u8) DestructError!BuiltinFn {
    for (builtins) |it| {
        if (std.mem.eql(u8, it.name, name)) {
            return it.impl;
        }
    }
    std.debug.print("Unknown function: '{s}'\n", .{name});
    return DestructError.unknown_function;
}

fn assertArgsEq(name: []const u8, expected: usize, actual: usize) !void {
    if (expected != actual) {
        std.debug.print(
            "Failed to execute '{s}', expects {d} arguments but got {d}\n",
            .{ name, expected, actual },
        );
        return DestructError.exec_arg_error;
    }
}

fn builtinUpper(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("upper", 1, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);

    const refBuf = try allocator.alloc(u8, arg1.len);
    _ = std.ascii.upperString(refBuf, arg1);
    return PrimitiveValue{ .chars = refBuf };
}

fn builtinLower(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("lower", 1, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);

    const refBuf = try allocator.alloc(u8, arg1.len);
    _ = std.ascii.lowerString(refBuf, arg1);
    return PrimitiveValue{ .chars = refBuf };
}

fn builtinFirst(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("first", 2, args.len);
    const arg1 = args[0];
    const asInt = @as(usize, @intCast(try (try resolvePrimitiveValue(io, allocator, refMap, line, args[1])).toInt()));

    var refStr = try resolveCharsValue(io, allocator, refMap, line, arg1);
    const result = refStr[0..@min(asInt, refStr.len)];
    return PrimitiveValue{ .chars = result };
}

fn builtinSlice(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if ((args.len != 2) and (args.len != 3)) {
        std.debug.print(
            "Failed to execute '{s}', expects 2 or 3 arguments but got {d}\n",
            .{ "slice", args.len },
        );
        return DestructError.exec_arg_error;
    }

    const val = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const start_arg = try (try resolvePrimitiveValue(io, allocator, refMap, line, args[1])).toInt();
    const len_arg = if (args.len == 3) try (try resolvePrimitiveValue(io, allocator, refMap, line, args[2])).toInt() else null;

    const val_len: i64 = @intCast(val.len);
    var start = start_arg;
    if (start < 0) start += val_len;
    if (start < 0) start = 0;
    if (start >= val_len) {
        return PrimitiveValue{ .chars = val[val.len..] };
    }
    const from: usize = @intCast(start);

    var end: usize = val.len;
    if (len_arg) |l| {
        if (l <= 0) {
            return PrimitiveValue{ .chars = val[from..from] };
        }
        const remaining = val_len - start;
        if (l < remaining) {
            end = @intCast(start + l);
        }
    }

    return PrimitiveValue{ .chars = val[from..end] };
}

fn builtinIndex(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("index", 2, args.len);
    const val = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const needle = try resolveCharsValue(io, allocator, refMap, line, args[1]);
    const found = std.mem.indexOf(u8, val, needle);
    return PrimitiveValue{ .int = if (found) |i| @intCast(i) else -1 };
}

fn builtinReplace(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if ((args.len % 2) != 1) {
        std.debug.print(
            "Failed to execute '{s}', expects a odd number of arguments arguments but got {d}\n",
            .{ "replace", args.len },
        );
        return DestructError.exec_arg_error;
    }

    var ret = try resolveCharsValue(io, allocator, refMap, line, args[0]);

    for (0..((args.len - 1) / 2)) |i| {
        const start = i * 2 + 1;
        const needle = try resolveCharsValue(io, allocator, refMap, line, args[start]);
        const replacement = try resolveCharsValue(io, allocator, refMap, line, args[start + 1]);

        if (needle.len == 0) continue;
        ret = try std.mem.replaceOwned(u8, allocator, ret, needle, replacement);
    }

    return PrimitiveValue{ .chars = ret };
}

fn builtinRepeat(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("repeat", 2, args.len);
    const val = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const n = try (try resolvePrimitiveValue(io, allocator, refMap, line, args[1])).toInt();

    if (n <= 0) {
        return PrimitiveValue{ .chars = "" };
    }
    const count = std.math.cast(usize, n) orelse return DestructError.Overflow;
    const total = std.math.mul(usize, val.len, count) catch return DestructError.Overflow;

    var buf = try allocator.alloc(u8, total);
    for (0..count) |i| {
        std.mem.copyForwards(u8, buf[i * val.len ..][0..val.len], val);
    }
    return PrimitiveValue{ .chars = buf };
}

fn builtinTrim(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if ((args.len != 1) and (args.len != 2)) {
        std.debug.print(
            "Failed to execute '{s}', expects 1 or 2 arguments but got {d}\n",
            .{ "trim", args.len },
        );
        return DestructError.exec_arg_error;
    }

    const v = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const trimChars = if (args.len == 2) try resolveCharsValue(io, allocator, refMap, line, args[1]) else " \t\r\n";

    const trimmed = std.mem.trim(u8, v, trimChars);

    return PrimitiveValue{ .chars = trimmed };
}

fn builtinRPad(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if ((args.len != 2) and (args.len != 3)) {
        std.debug.print(
            "Failed to execute '{s}', expects 2 or 3 arguments but got {d}\n",
            .{ "rpad", args.len },
        );
        return DestructError.exec_arg_error;
    }
    const arg1 = args[0];
    const asInt = @as(usize, @intCast(try (try resolvePrimitiveValue(io, allocator, refMap, line, args[1])).toInt()));

    const refStr = try resolveCharsValue(io, allocator, refMap, line, arg1);
    //Exit early if no padding is nneeded
    if (refStr.len >= asInt) {
        return PrimitiveValue{ .chars = refStr };
    }
    const filler = if (args.len == 3) try resolveCharsValue(io, allocator, refMap, line, args[2]) else " ";
    if (filler.len == 0) {
        return PrimitiveValue{ .chars = refStr };
    }
    var result = try allocator.alloc(u8, asInt);

    for (0..asInt) |i| {
        if (i < refStr.len) {
            result[i] = refStr[i];
        } else {
            const foff = (i - refStr.len) % filler.len;
            result[i] = filler[foff];
        }
    }
    return PrimitiveValue{ .chars = result };
}

fn builtinLPad(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if ((args.len != 2) and (args.len != 3)) {
        std.debug.print(
            "Failed to execute '{s}', expects 2 or 3 arguments but got {d}\n",
            .{ "lpad", args.len },
        );
        return DestructError.exec_arg_error;
    }
    const arg1 = args[0];
    const asInt = @as(usize, @intCast(try (try resolvePrimitiveValue(io, allocator, refMap, line, args[1])).toInt()));

    const refStr = try resolveCharsValue(io, allocator, refMap, line, arg1);

    if (refStr.len >= asInt) {
        return PrimitiveValue{ .chars = refStr };
    }

    const filler = if (args.len == 3) try resolveCharsValue(io, allocator, refMap, line, args[2]) else " ";
    if (filler.len == 0) {
        return PrimitiveValue{ .chars = refStr };
    }

    var result = try allocator.alloc(u8, asInt);
    const refOffset = asInt - refStr.len;

    for (0..asInt) |i| {
        if (i >= refOffset) {
            result[i] = refStr[i - refOffset];
        } else {
            const foff = i % filler.len;
            result[i] = filler[foff];
        }
    }
    return PrimitiveValue{ .chars = result };
}

fn builtinStr(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    var strBuf = std.ArrayList(u8).empty;
    for (args) |a| {
        try strBuf.appendSlice(allocator, try resolveCharsValue(io, allocator, refMap, line, a));
    }
    return PrimitiveValue{ .chars = strBuf.items };
}

fn builtinCmd(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if (args.len == 0) {
        std.debug.print(
            "Failed to execute '{s}', expects atleast 1 arguments but got {d}\n",
            .{ "cmd", args.len },
        );
        return DestructError.exec_arg_error;
    }

    var argbuff = std.ArrayList([]const u8).empty;

    for (args) |a| {
        try argbuff.append(allocator, try resolveCharsValue(io, allocator, refMap, line, a));
    }

    const cp = std.process.run(allocator, io, .{ .argv = argbuff.items }) catch {
        std.debug.print("Failed to execute '{s}'\n", .{argbuff.items[0]});

        return DestructError.invocation_error;
    };

    if (!cp.term.success()) {
        std.debug.print("Command '{s}' failed\n", .{argbuff.items[0]});

        return DestructError.invocation_error;
    }

    var outStr: []u8 = undefined;
    const out = cp.stdout;
    if ((out.len > 0) and (std.ascii.isWhitespace(out[out.len - 1]))) {
        outStr = out[0 .. out.len - 1];
    } else {
        outStr = out;
    }
    return PrimitiveValue{ .chars = outStr };
}

fn builtinPipeCmd(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if (args.len <= 1) {
        std.debug.print(
            "Failed to execute '{s}', expects atleast 2 arguments but got {d}\n",
            .{ "pipe", args.len },
        );
        return DestructError.exec_arg_error;
    }

    const cmd = try resolveCharsValue(io, allocator, refMap, line, args[1]);
    const data = try resolveCharsValue(io, allocator, refMap, line, args[0]);

    var argbuff = std.ArrayList([]const u8).empty;

    try argbuff.append(allocator, cmd);
    for (args[2..]) |a| {
        try argbuff.append(allocator, try resolveCharsValue(io, allocator, refMap, line, a));
    }

    var child = std.process.spawn(io, .{
        .argv = argbuff.items,
        .stdin = .pipe,
        .stdout = .pipe,
        .stderr = .pipe,
    }) catch {
        return DestructError.invocation_error;
    };
    defer child.kill(io);

    child.stdin.?.writeStreamingAll(io, data) catch {
        return DestructError.invocation_error;
    };
    child.stdin.?.close(io);
    child.stdin = null;

    var multi_reader_buffer: std.Io.File.MultiReader.Buffer(2) = undefined;
    var multi_reader: std.Io.File.MultiReader = undefined;
    multi_reader.init(allocator, io, multi_reader_buffer.toStreams(), &.{ child.stdout.?, child.stderr.? });
    defer multi_reader.deinit();

    while (multi_reader.fill(64, .none)) |_| {} else |err| switch (err) {
        error.EndOfStream => {},
        else => return DestructError.invocation_error,
    }
    multi_reader.checkAnyError() catch {
        return DestructError.invocation_error;
    };

    const term = child.wait(io) catch {
        std.debug.print("Failed to execute '{s}'\n", .{argbuff.items[0]});

        return DestructError.invocation_error;
    };

    if (!term.success()) {
        std.debug.print("Command '{s}' failed\n", .{argbuff.items[0]});

        return DestructError.invocation_error;
    }

    const out = multi_reader.toOwnedSlice(0) catch {
        return DestructError.invocation_error;
    };

    var outStr: []u8 = undefined;
    if ((out.len > 0) and (std.ascii.isWhitespace(out[out.len - 1]))) {
        outStr = out[0 .. out.len - 1];
    } else {
        outStr = out;
    }
    return PrimitiveValue{ .chars = outStr };
}

//Comparisons
fn primBool(b: bool) PrimitiveValue {
    return PrimitiveValue{ .bool = b };
}

fn builtinEq(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("eq", 2, args.len);
    if (debug) {
        std.debug.print("builtinEq \n", .{});
    }

    var arg1 = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);
    var arg2 = try resolvePrimitiveValue(io, allocator, refMap, line, args[1]);

    if (@as(PrimitiveValueType, arg1) == @as(PrimitiveValueType, arg2)) {
        return switch (arg1) {
            .chars => primBool(std.mem.eql(u8, arg1.chars, arg2.chars)),
            .int => primBool(arg1.int == arg2.int),
            .bool => primBool(arg1.bool == arg2.bool),
        };
    } else {
        //convert both to str and compare
        return primBool(std.mem.eql(u8, try arg1.toChars(allocator), try arg2.toChars(allocator)));
    }
}

fn builtinStartsWith(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("startsWith", 2, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const arg2 = try resolveCharsValue(io, allocator, refMap, line, args[1]);
    const ret = std.mem.startsWith(u8, arg1, arg2);
    if (debug) {
        std.debug.print("startsWith {s} {s} {any}\n", .{ arg1, arg2, ret });
    }
    return PrimitiveValue{ .bool = ret };
}

fn builtinEndsWith(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("endsWith", 2, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const arg2 = try resolveCharsValue(io, allocator, refMap, line, args[1]);
    return PrimitiveValue{ .bool = std.mem.endsWith(u8, arg1, arg2) };
}

fn builtinContains(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("contains", 2, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    const arg2 = try resolveCharsValue(io, allocator, refMap, line, args[1]);
    return PrimitiveValue{ .bool = std.mem.indexOf(u8, arg1, arg2) != null };
}

fn builtinLength(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("length", 1, args.len);
    const arg1 = try resolveCharsValue(io, allocator, refMap, line, args[0]);
    return PrimitiveValue{ .int = @intCast(arg1.len) };
}

fn builtinGt(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("gt", 2, args.len);
    const arg1 = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);
    const arg2 = try resolvePrimitiveValue(io, allocator, refMap, line, args[1]);
    const gt = try isGreaterThan(allocator, arg1, arg2);

    return PrimitiveValue{ .bool = gt };
}

fn builtinLt(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("lt", 2, args.len);
    const arg1 = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);
    const arg2 = try resolvePrimitiveValue(io, allocator, refMap, line, args[1]);
    const lt = try isLessThan(allocator, arg1, arg2);
    return PrimitiveValue{ .bool = lt };
}

fn builtinIf(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("if", 3, args.len);
    var arg1 = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);

    if (debug) {
        std.debug.print("builtinIf {any} \n", .{arg1.toBool()});
    }

    if (arg1.toBool()) {
        return try resolvePrimitiveValue(io, allocator, refMap, line, args[1]);
    } else {
        return resolvePrimitiveValue(io, allocator, refMap, line, args[2]);
    }
}

fn builtinNot(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    try assertArgsEq("not", 1, args.len);
    var arg1 = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);

    return PrimitiveValue{ .bool = !arg1.toBool() };
}

fn builtinAnd(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    for (args) |arg| {
        var v = try resolvePrimitiveValue(io, allocator, refMap, line, arg);
        if (!v.toBool()) {
            return PrimitiveValue{ .bool = false };
        }
    }
    return PrimitiveValue{ .bool = true };
}

fn builtinOr(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    for (args) |arg| {
        var v = try resolvePrimitiveValue(io, allocator, refMap, line, arg);
        if (v.toBool()) {
            return PrimitiveValue{ .bool = true };
        }
    }
    return PrimitiveValue{ .bool = false };
}

fn isLessThan(allocator: Allocator, a: PrimitiveValue, b: PrimitiveValue) !bool {
    if ((a == PrimitiveValueType.int) or (b == PrimitiveValueType.int)) {
        const int1 = a.toInt() catch null;
        const int2 = b.toInt() catch null;
        if (int1) |in1| {
            if (int2) |in2| {
                return in1 < in2;
            }
        }
    }
    const char1 = try a.toChars(allocator);
    const char2 = try b.toChars(allocator);
    const cmp = std.mem.order(u8, char1, char2);
    return cmp == std.math.Order.lt;
}

fn isGreaterThan(allocator: Allocator, a: PrimitiveValue, b: PrimitiveValue) !bool {
    if ((a == PrimitiveValueType.int) or (b == PrimitiveValueType.int)) {
        const int1 = a.toInt() catch null;
        const int2 = b.toInt() catch null;
        if (int1) |in1| {
            if (int2) |in2| {
                return in1 > in2;
            }
        }
    }
    const char1 = try a.toChars(allocator);
    const char2 = try b.toChars(allocator);
    const cmp = std.mem.order(u8, char1, char2);
    return cmp == std.math.Order.gt;
}

fn builtinMin(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if (args.len < 1) {
        std.debug.print(
            "Failed to execute '{s}', expects atleast 1 arguments but got {d}\n",
            .{ "min", args.len },
        );
        return DestructError.exec_arg_error;
    }

    var ret: PrimitiveValue = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);

    for (args[1..]) |arg| {
        const newVal = try resolvePrimitiveValue(io, allocator, refMap, line, arg);
        if (try isLessThan(allocator, newVal, ret)) {
            ret = newVal;
        }
    }

    return ret;
}

fn builtinMax(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    if (args.len < 1) {
        std.debug.print(
            "Failed to execute '{s}', expects atleast 1 arguments but got {d}\n",
            .{ "max", args.len },
        );
        return DestructError.exec_arg_error;
    }

    var ret: PrimitiveValue = try resolvePrimitiveValue(io, allocator, refMap, line, args[0]);

    for (args[1..]) |arg| {
        const newVal = try resolvePrimitiveValue(io, allocator, refMap, line, arg);
        if (try isGreaterThan(allocator, newVal, ret)) {
            ret = newVal;
        }
    }

    return ret;
}

fn builtinSum(io: std.Io, allocator: Allocator, refMap: []const RefMap, line: [][]const u8, args: []const AstNode) !PrimitiveValue {
    var total: i64 = 0;
    for (args) |arg| {
        const v = try (try resolvePrimitiveValue(io, allocator, refMap, line, arg)).toInt();
        total = std.math.add(i64, total, v) catch return DestructError.Overflow;
    }
    return PrimitiveValue{ .int = total };
}
