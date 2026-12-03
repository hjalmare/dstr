const std = @import("std");
const runtime = @import("runtime.zig");
const debug = false;
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;
const AstNode = runtime.AstNode;
const AstNodeType = runtime.AstNodeType;
const DestructError = runtime.DestructError;
const RefMap = runtime.RefMap;
const ScopeDef = runtime.ScopeDef;
const resolvePrimitiveValue = runtime.resolvePrimitiveValue;
const resolveCharsValue = runtime.resolveCharsValue;

pub const StreamStepType = enum { collect, systemOut, exec, filter, eval, skip, first, let, sort, reduce, tail, uniq, takeWhile, dropWhile, number, join };
pub const StreamStep = union(StreamStepType) {
    collect: CollectStep,
    systemOut: SystemOutStep,
    exec: ExecStep,
    filter: FilterStep,
    eval: EvalStep,
    skip: SkipStep,
    first: FirstStep,
    let: LetStep,
    sort: SortStep,
    reduce: ReduceStep,
    tail: TailStep,
    uniq: UniqStep,
    takeWhile: TakeWhileStep,
    dropWhile: DropWhileStep,
    number: NumberStep,
    join: JoinStep,

    pub fn accept(self: *StreamStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        return switch (self.*) {
            .collect => try self.collect.accept(ctx, line),
            .systemOut => try self.systemOut.accept(ctx, line),
            .exec => try self.exec.accept(ctx, line),
            .filter => try self.filter.accept(ctx, line_allocator, refMap, line),
            .eval => try self.eval.accept(ctx, line_allocator, refMap, line),
            .skip => try self.skip.accept(ctx, line_allocator, refMap, line),
            .first => try self.first.accept(ctx, line_allocator, refMap, line),
            .let => try self.let.accept(ctx, line_allocator, refMap, line),
            .sort => try self.sort.accept(ctx, line_allocator, refMap, line),
            .reduce => try self.reduce.accept(ctx, line_allocator, refMap, line),
            .tail => try self.tail.accept(ctx, line_allocator, refMap, line),
            .uniq => try self.uniq.accept(ctx, line_allocator, refMap, line),
            .takeWhile => try self.takeWhile.accept(ctx, line_allocator, refMap, line),
            .dropWhile => try self.dropWhile.accept(ctx, line_allocator, refMap, line),
            .number => try self.number.accept(ctx, line_allocator, refMap, line),
            .join => try self.join.accept(ctx, line_allocator, refMap, line),
        };
    }

    pub fn reset(self: *StreamStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        return switch (self.*) {
            .collect => try self.collect.reset(ctx),
            .systemOut => try self.systemOut.reset(ctx),
            .exec => try self.exec.reset(ctx),
            .filter => try self.filter.reset(ctx, line_allocator),
            .eval => try self.eval.reset(ctx, line_allocator),
            .skip => try self.skip.reset(ctx, line_allocator),
            .first => try self.first.reset(ctx, line_allocator),
            .let => try self.let.reset(ctx, line_allocator),
            .sort => try self.sort.reset(ctx, line_allocator),
            .reduce => try self.reduce.reset(ctx, line_allocator),
            .tail => try self.tail.reset(ctx, line_allocator),
            .uniq => try self.uniq.reset(ctx, line_allocator),
            .takeWhile => try self.takeWhile.reset(ctx, line_allocator),
            .dropWhile => try self.dropWhile.reset(ctx, line_allocator),
            .number => try self.number.reset(ctx, line_allocator),
            .join => try self.join.reset(ctx, line_allocator),
        };
    }
};

const StreamStepFactory = *const fn (Allocator, []AstNode, nextStep: *StreamStep) DestructError!*StreamStep;
pub const StreamStepItem = struct {
    name: []const u8,
    factory: StreamStepFactory,
};

const streamSteps = [_]StreamStepItem{
    StreamStepItem{ .name = "filter", .factory = FilterStep.factory },
    StreamStepItem{ .name = "skip", .factory = SkipStep.factory },
    StreamStepItem{ .name = "first", .factory = FirstStep.factory },
    StreamStepItem{ .name = "let", .factory = LetStep.factory },
    StreamStepItem{ .name = "sort", .factory = SortStep.factory },
    StreamStepItem{ .name = "reduce", .factory = ReduceStep.factory },
    StreamStepItem{ .name = "tail", .factory = TailStep.factory },
    StreamStepItem{ .name = "uniq", .factory = UniqStep.factory },
    StreamStepItem{ .name = "takeWhile", .factory = TakeWhileStep.factory },
    StreamStepItem{ .name = "dropWhile", .factory = DropWhileStep.factory },
    StreamStepItem{ .name = "number", .factory = NumberStep.factory },
    StreamStepItem{ .name = "join", .factory = JoinStep.factory },
};

pub fn resolveStreamStep(programAllocator: Allocator, name: []const u8, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
    for (streamSteps) |ss| {
        if (std.mem.eql(u8, name, ss.name)) {
            return ss.factory(programAllocator, argList, nextStep);
        }
    }
    std.debug.print("Unknown stream step: {s}\n", .{name});
    return DestructError.unexpected_char;
}

const BufferedLine = struct {
    refMap: []const RefMap,
    line: [][]const u8,
};

fn copyBufferedLine(programAllocator: Allocator, refMap: []const RefMap, line: [][]const u8) !BufferedLine {
    var lineBuff = try programAllocator.alloc([]const u8, line.len);
    for (line, 0..) |itm, i| {
        const newItm = try programAllocator.alloc(u8, itm.len);
        std.mem.copyForwards(u8, newItm, itm);
        lineBuff[i] = newItm;
    }
    return .{
        .refMap = try programAllocator.dupe(RefMap, refMap),
        .line = lineBuff,
    };
}

fn joinLine(allocator: Allocator, line: [][]const u8) ![]const u8 {
    var buf = ArrayList(u8).empty;
    for (line, 0..) |f, i| {
        if (i != 0) try buf.append(allocator, 0);
        try buf.appendSlice(allocator, f);
    }
    return buf.items;
}

fn literalString(allocator: Allocator, node: AstNode) !?[]const u8 {
    switch (node) {
        .chars => return node.chars,
        .fun => |fun| {
            if (!std.mem.eql(u8, fun.name, "str")) return null;
            var buf = ArrayList(u8).empty;
            for (fun.args) |a| {
                if (a != AstNodeType.chars) return null;
                try buf.appendSlice(allocator, a.chars);
            }
            return buf.items;
        },
        else => return null,
    }
}

pub const FilterStep = struct {
    next: *StreamStep,
    predicates: []const AstNode,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{
            .filter = FilterStep{
                .next = nextStep,
                .predicates = argList,
            },
        };
        return ret;
    }

    pub fn accept(self: FilterStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        for (self.predicates) |pred| {
            const p = (try resolvePrimitiveValue(ctx, line_allocator, refMap, line, pred)).toBool();

            if (!p) {
                return true;
            }
        }

        return try self.next.accept(ctx, line_allocator, refMap, line);
    }

    pub fn reset(self: *FilterStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        try self.next.reset(ctx, line_allocator);
    }
};

pub const SkipStep = struct {
    next: *StreamStep,
    skipCount: i64,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1) or (argList[0] != AstNodeType.int)) {
            std.debug.print("Skip step requires one integer param\n", .{});
            return DestructError.unexpected_char;
        }

        const ret = try programAllocator.create(StreamStep);
        ret.* = .{
            .skip = SkipStep{ .next = nextStep, .skipCount = argList[0].int },
        };
        return ret;
    }

    pub fn accept(self: *SkipStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.skipCount > 0) {
            self.skipCount -= 1;
            return true;
        } else {
            return try self.next.accept(ctx, line_allocator, refMap, line);
        }
    }
    pub fn reset(self: *SkipStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        try self.next.reset(ctx, line_allocator);
    }
};

pub const FirstStep = struct {
    next: *StreamStep,
    count: i64,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1) or (argList[0] != AstNodeType.int)) {
            std.debug.print("First step requires one integer param\n", .{});
            return DestructError.unexpected_char;
        }
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{
            .first = FirstStep{
                .next = nextStep,
                .count = argList[0].int,
            },
        };
        return ret;
    }

    pub fn accept(self: *FirstStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.count > 0) {
            self.count -= 1;
            return try self.next.accept(ctx, line_allocator, refMap, line);
        } else {
            return false;
        }
    }

    pub fn reset(self: *FirstStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        try self.next.reset(ctx, line_allocator);
    }
};

pub const LetStep = struct {
    next: *StreamStep,
    scopeDefs: []const ScopeDef,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1) or (argList[0] != AstNodeType.scopeDefs)) {
            std.debug.print("Let step requires one scope definition param\n", .{});
            return DestructError.unexpected_char;
        }

        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .let = LetStep{
            .next = nextStep,
            .scopeDefs = argList[0].scopeDefs,
        } };
        return ret;
    }

    pub fn accept(self: *LetStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var outrefs = try line_allocator.alloc(RefMap, self.scopeDefs.len);
        var outLine = try line_allocator.alloc([]const u8, self.scopeDefs.len);
        for (self.scopeDefs, 0..) |sd, i| {
            outrefs[i] = RefMap{ .name = sd.sym, .offset = @intCast(i) };
            const p = try resolveCharsValue(ctx, line_allocator, refMap, line, sd.node);
            outLine[i] = p;
        }

        return self.next.accept(ctx, line_allocator, outrefs, outLine);
    }

    pub fn reset(self: *LetStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        try self.next.reset(ctx, line_allocator);
    }
};

pub const SortStep = struct {
    next: *StreamStep,
    sortBy: AstNode,
    programAllocator: Allocator,
    bufferedInput: ArrayList(BufferedLine),

    const SortRef = struct {
        value: []const u8,
        index: usize,
    };

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1)) {
            std.debug.print("Sort step requires one value to sort by param\n", .{});
            return DestructError.unexpected_char;
        }

        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .sort = SortStep{
            .programAllocator = programAllocator,
            .next = nextStep,
            .sortBy = argList[0],
            .bufferedInput = ArrayList(BufferedLine).empty,
        } };
        return ret;
    }

    pub fn accept(self: *SortStep, _: *const runtime.Context, _: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        const ss = try copyBufferedLine(self.programAllocator, refMap, line);
        try self.bufferedInput.append(self.programAllocator, ss);
        return true;
    }

    fn sortFun(_: void, a: SortRef, b: SortRef) bool {
        const a_int = std.fmt.parseInt(i64, a.value, 10) catch null;
        const b_int = std.fmt.parseInt(i64, b.value, 10) catch null;
        if (a_int) |ai| {
            if (b_int) |bi| {
                return ai < bi;
            }
        }
        return std.mem.lessThan(u8, a.value, b.value);
    }

    pub fn reset(self: *SortStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        var sortRefs = try line_allocator.alloc(SortRef, self.bufferedInput.items.len);
        var sort_count: usize = 0;
        for (self.bufferedInput.items, 0..) |b, i| {
            const sortVal = resolveCharsValue(ctx, line_allocator, b.refMap, b.line, self.sortBy) catch |err| {
                if (err == DestructError.missing_input) continue;
                return err;
            };
            sortRefs[sort_count] = SortRef{
                .value = sortVal,
                .index = i,
            };
            sort_count += 1;
        }
        std.sort.block(SortRef, sortRefs[0..sort_count], {}, sortFun);
        for (sortRefs[0..sort_count]) |s| {
            const i = self.bufferedInput.items[s.index];
            const cont = self.next.accept(ctx, line_allocator, i.refMap, i.line) catch |err| {
                if (err == DestructError.missing_input) continue;
                return err;
            };
            if (!cont) break;
        }
        try self.next.reset(ctx, line_allocator);
    }
};

pub const TailStep = struct {
    next: *StreamStep,
    programAllocator: Allocator,
    bufferedInput: []BufferedLine,
    writeIndex: usize = 0,
    count: usize = 0,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1) or (argList[0] != AstNodeType.int)) {
            std.debug.print("Tail step requires one integer param\n", .{});
            return DestructError.unexpected_char;
        }
        if (argList[0].int < 0) {
            std.debug.print("Tail step requires a non-negative integer\n", .{});
            return DestructError.unexpected_char;
        }
        const n: usize = @intCast(argList[0].int);
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .tail = TailStep{
            .next = nextStep,
            .programAllocator = programAllocator,
            .bufferedInput = try programAllocator.alloc(BufferedLine, n),
        } };
        return ret;
    }

    pub fn accept(self: *TailStep, _: *const runtime.Context, _: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        const n = self.bufferedInput.len;
        if (n == 0) return true;
        self.bufferedInput[self.writeIndex] = try copyBufferedLine(self.programAllocator, refMap, line);
        self.writeIndex = (self.writeIndex + 1) % n;
        if (self.count < n) self.count += 1;
        return true;
    }

    pub fn reset(self: *TailStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        const n = self.bufferedInput.len;
        if (n > 0) {
            const start = (self.writeIndex + n - self.count) % n;
            var i: usize = 0;
            while (i < self.count) : (i += 1) {
                const entry = self.bufferedInput[(start + i) % n];
                const cont = self.next.accept(ctx, line_allocator, entry.refMap, entry.line) catch |err| {
                    if (err == DestructError.missing_input) continue;
                    return err;
                };
                if (!cont) break;
            }
        }
        try self.next.reset(ctx, line_allocator);
    }
};

pub const UniqStep = struct {
    next: *StreamStep,
    programAllocator: Allocator,
    key: ?AstNode,
    previous: []u8,
    previous_len: usize = 0,
    has_previous: bool = false,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if (argList.len > 1) {
            std.debug.print("Uniq step takes zero or one param\n", .{});
            return DestructError.unexpected_char;
        }
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .uniq = UniqStep{
            .next = nextStep,
            .programAllocator = programAllocator,
            .key = if (argList.len == 1) argList[0] else null,
            .previous = try programAllocator.alloc(u8, 0),
        } };
        return ret;
    }

    pub fn accept(self: *UniqStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        const key = if (self.key) |k|
            try resolveCharsValue(ctx, line_allocator, refMap, line, k)
        else
            try joinLine(line_allocator, line);

        if (self.has_previous and self.previous_len == key.len and std.mem.eql(u8, self.previous[0..self.previous_len], key)) {
            return true;
        }
        if (key.len > self.previous.len) {
            self.previous = try self.programAllocator.alloc(u8, key.len);
        }
        @memcpy(self.previous[0..key.len], key);
        self.previous_len = key.len;
        self.has_previous = true;
        return self.next.accept(ctx, line_allocator, refMap, line);
    }

    pub fn reset(self: *UniqStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        self.previous_len = 0;
        self.has_previous = false;
        try self.next.reset(ctx, line_allocator);
    }
};

pub const TakeWhileStep = struct {
    next: *StreamStep,
    predicate: AstNode,
    done: bool = false,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if (argList.len != 1) {
            std.debug.print("TakeWhile step requires one predicate param\n", .{});
            return DestructError.unexpected_char;
        }
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .takeWhile = TakeWhileStep{ .next = nextStep, .predicate = argList[0] } };
        return ret;
    }

    pub fn accept(self: *TakeWhileStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.done) return false;
        const p = (try resolvePrimitiveValue(ctx, line_allocator, refMap, line, self.predicate)).toBool();
        if (!p) {
            self.done = true;
            return false;
        }
        return self.next.accept(ctx, line_allocator, refMap, line);
    }

    pub fn reset(self: *TakeWhileStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        self.done = false;
        try self.next.reset(ctx, line_allocator);
    }
};

pub const DropWhileStep = struct {
    next: *StreamStep,
    predicate: AstNode,
    dropping: bool = true,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if (argList.len != 1) {
            std.debug.print("DropWhile step requires one predicate param\n", .{});
            return DestructError.unexpected_char;
        }
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .dropWhile = DropWhileStep{ .next = nextStep, .predicate = argList[0] } };
        return ret;
    }

    pub fn accept(self: *DropWhileStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.dropping) {
            const p = (try resolvePrimitiveValue(ctx, line_allocator, refMap, line, self.predicate)).toBool();
            if (p) return true;
            self.dropping = false;
        }
        return self.next.accept(ctx, line_allocator, refMap, line);
    }

    pub fn reset(self: *DropWhileStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        self.dropping = true;
        try self.next.reset(ctx, line_allocator);
    }
};

pub const NumberStep = struct {
    next: *StreamStep,
    counter: i64 = 1,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if (argList.len != 0) {
            std.debug.print("Number step takes no params\n", .{});
            return DestructError.unexpected_char;
        }
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .number = NumberStep{ .next = nextStep } };
        return ret;
    }

    pub fn accept(self: *NumberStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var newLine = try line_allocator.alloc([]const u8, line.len + 1);
        newLine[0] = try std.fmt.allocPrint(line_allocator, "{d}", .{self.counter});
        @memcpy(newLine[1..], line);

        var newRefs = try line_allocator.alloc(RefMap, refMap.len + 1);
        newRefs[0] = .{ .name = "number", .offset = 0 };
        for (refMap, 0..) |r, i| {
            const offset = if (r.offset >= 0) r.offset + 1 else r.offset;
            newRefs[i + 1] = .{ .name = r.name, .offset = offset };
        }
        self.counter += 1;
        return self.next.accept(ctx, line_allocator, newRefs, newLine);
    }

    pub fn reset(self: *NumberStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        self.counter = 1;
        try self.next.reset(ctx, line_allocator);
    }
};

pub const JoinStep = struct {
    next: *StreamStep,
    programAllocator: Allocator,
    separator: []const u8,
    bufferedInput: ArrayList(BufferedLine),

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if (argList.len != 1) {
            std.debug.print("Join step requires one string separator param\n", .{});
            return DestructError.unexpected_char;
        }
        const sep = (try literalString(programAllocator, argList[0])) orelse {
            std.debug.print("Join step requires one string separator param\n", .{});
            return DestructError.unexpected_char;
        };
        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .join = JoinStep{
            .next = nextStep,
            .programAllocator = programAllocator,
            .separator = sep,
            .bufferedInput = ArrayList(BufferedLine).empty,
        } };
        return ret;
    }

    pub fn accept(self: *JoinStep, _: *const runtime.Context, _: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        const entry = try copyBufferedLine(self.programAllocator, refMap, line);
        try self.bufferedInput.append(self.programAllocator, entry);
        return true;
    }

    pub fn reset(self: *JoinStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        if (self.bufferedInput.items.len == 0) {
            try self.next.reset(ctx, line_allocator);
            return;
        }

        var total: usize = 0;
        var field_count: usize = 0;
        for (self.bufferedInput.items) |entry| {
            for (entry.line) |f| {
                total += f.len;
                field_count += 1;
            }
        }
        if (field_count > 1) total += self.separator.len * (field_count - 1);

        var joined = try line_allocator.alloc(u8, total);
        var pos: usize = 0;
        var first = true;
        for (self.bufferedInput.items) |entry| {
            for (entry.line) |f| {
                if (!first) {
                    @memcpy(joined[pos..][0..self.separator.len], self.separator);
                    pos += self.separator.len;
                }
                @memcpy(joined[pos..][0..f.len], f);
                pos += f.len;
                first = false;
            }
        }

        var refs = try line_allocator.alloc(RefMap, 1);
        refs[0] = .{ .name = "joined", .offset = 0 };
        var out = try line_allocator.alloc([]const u8, 1);
        out[0] = joined;
        _ = self.next.accept(ctx, line_allocator, refs, out[0..]) catch |err| {
            if (err != DestructError.missing_input) return err;
        };
        try self.next.reset(ctx, line_allocator);
    }
};

pub const ReduceStep = struct {
    next: *StreamStep,
    scopeDefs: []const ScopeDef,
    programAllocator: Allocator,
    accummulators: [][]u8,
    views: [][]const u8,

    pub fn factory(programAllocator: Allocator, argList: []AstNode, nextStep: *StreamStep) DestructError!*StreamStep {
        if ((argList.len != 1) or (argList[0] != AstNodeType.scopeDefs)) {
            std.debug.print("Let step requires one scope definition param\n", .{});
            return DestructError.unexpected_char;
        }
        //TODO: validate that the root of each scopedef is max, min etc
        for (argList[0].scopeDefs) |sd| {
            if (sd.node != AstNodeType.fun) {
                std.debug.print("Reduce step requires function expressions\n", .{});
                return DestructError.unexpected_char;
            }
        }

        var acc = try programAllocator.alloc([]u8, argList[0].scopeDefs.len);
        var views = try programAllocator.alloc([]const u8, argList[0].scopeDefs.len);

        for (argList[0].scopeDefs, 0..) |_, i| {
            acc[i] = try programAllocator.alloc(u8, 1024);
            views[i] = acc[i][0..0];
        }

        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .reduce = ReduceStep{
            .next = nextStep,
            .scopeDefs = argList[0].scopeDefs,
            .programAllocator = programAllocator,
            .accummulators = acc,
            .views = views,
        } };
        return ret;
    }

    pub fn accept(self: *ReduceStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        for (self.scopeDefs, 0..) |pred, i| {
            var p: []const u8 = undefined;
            if (self.views[i].len > 0) {
                const fun = pred.node.fun;
                const newArgs = try line_allocator.alloc(AstNode, fun.args.len + 1);
                for (fun.args, 0..) |a, ai| {
                    newArgs[ai] = a;
                }
                newArgs[newArgs.len - 1] = runtime.AstNode{ .chars = self.views[i] };
                const res = try fun.impl(ctx, line_allocator, refMap, line, newArgs);
                p = try res.toChars(line_allocator);
            } else {
                p = try resolveCharsValue(ctx, line_allocator, refMap, line, pred.node);
            }
            //Grow the accumulator if the new value does not fit
            if (p.len > self.accummulators[i].len) {
                self.accummulators[i] = try self.programAllocator.alloc(u8, p.len);
            }
            std.mem.copyForwards(u8, self.accummulators[i], p);
            self.views[i] = self.accummulators[i][0..p.len];
        }
        return true;
    }

    pub fn reset(self: *ReduceStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        var outrefs = try line_allocator.alloc(RefMap, self.scopeDefs.len);

        for (self.scopeDefs, 0..) |sd, i| {
            outrefs[i] = RefMap{ .name = sd.sym, .offset = @intCast(i) };
        }
        _ = self.next.accept(ctx, line_allocator, outrefs, self.views) catch |err| {
            if (err != DestructError.missing_input) return err;
        };
        try self.next.reset(ctx, line_allocator);
    }
};

pub const EvalStep = struct {
    next: *StreamStep,
    expressions: []const AstNode,

    pub fn accept(self: EvalStep, ctx: *const runtime.Context, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var ret = ArrayList([]const u8).empty;
        for (self.expressions) |pred| {
            const p = try resolveCharsValue(ctx, line_allocator, refMap, line, pred);

            try ret.append(line_allocator, p);
        }

        return try self.next.accept(ctx, line_allocator, refMap, ret.items);
    }
    pub fn reset(self: *EvalStep, ctx: *const runtime.Context, line_allocator: Allocator) DestructError!void {
        try self.next.reset(ctx, line_allocator);
    }
};

pub const SystemOutStep = struct {
    writer: std.Io.File,

    pub fn accept(self: SystemOutStep, ctx: *const runtime.Context, line: [][]const u8) DestructError!bool {
        for (line, 0..) |o, i| {
            if (i != 0) {
                try self.write(ctx.io, " ");
            }
            try self.write(ctx.io, o);
        }
        try self.write(ctx.io, "\n");
        return true;
    }

    fn write(self: SystemOutStep, io: std.Io, bytes: []const u8) DestructError!void {
        std.Io.File.writeStreamingAll(self.writer, io, bytes) catch |err| {
            if (err == error.BrokenPipe) {
                return DestructError.StreamClosed;
            } else {
                return DestructError.undefined;
            }
        };
    }
    pub fn reset(_: *SystemOutStep, _: *const runtime.Context) DestructError!void {}
};

pub const ExecStep = struct {
    allocator: Allocator,
    cmd: []const u8,

    pub fn accept(self: ExecStep, ctx: *const runtime.Context, line: [][]const u8) !bool {
        var cmdLine = ArrayList([]const u8).empty;
        try cmdLine.append(self.allocator, self.cmd);
        try cmdLine.appendSlice(self.allocator, line);
        var child = std.process.spawn(ctx.io, .{ .argv = cmdLine.items }) catch {
            std.debug.print("Failed to execute '{s}'\n", .{self.cmd});
            std.process.exit(1);
        };
        defer child.kill(ctx.io);
        _ = child.wait(ctx.io) catch {
            std.debug.print("Failed to execute '{s}'\n", .{self.cmd});
            std.process.exit(1);
        };
        return true;
    }

    pub fn reset(_: *ExecStep, _: *const runtime.Context) DestructError!void {}
};

pub const CollectStep = struct {
    allocator: Allocator,
    items: ArrayList([][]const u8),

    pub fn accept(self: *CollectStep, _: *const runtime.Context, line: [][]const u8) !bool {
        try self.items.append(self.allocator, line);
        return true;
    }
    pub fn reset(_: *CollectStep, _: *const runtime.Context) DestructError!void {}
};
