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

pub const StreamStepType = enum { collect, systemOut, exec, filter, eval, skip, first, let, sort, reduce };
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

    pub fn accept(self: *StreamStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        return switch (self.*) {
            .collect => try self.collect.accept(io, line),
            .systemOut => try self.systemOut.accept(io, line),
            .exec => try self.exec.accept(io, line),
            .filter => try self.filter.accept(io, line_allocator, refMap, line),
            .eval => try self.eval.accept(io, line_allocator, refMap, line),
            .skip => try self.skip.accept(io, line_allocator, refMap, line),
            .first => try self.first.accept(io, line_allocator, refMap, line),
            .let => try self.let.accept(io, line_allocator, refMap, line),
            .sort => try self.sort.accept(io, line_allocator, refMap, line),
            .reduce => try self.reduce.accept(io, line_allocator, refMap, line),
        };
    }

    pub fn reset(self: *StreamStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        return switch (self.*) {
            .collect => try self.collect.reset(io),
            .systemOut => try self.systemOut.reset(io),
            .exec => try self.exec.reset(io),
            .filter => try self.filter.reset(io, line_allocator),
            .eval => try self.eval.reset(io, line_allocator),
            .skip => try self.skip.reset(io, line_allocator),
            .first => try self.first.reset(io, line_allocator),
            .let => try self.let.reset(io, line_allocator),
            .sort => try self.sort.reset(io, line_allocator),
            .reduce => try self.reduce.reset(io, line_allocator),
        };
    }
};

const StreamStepFactoryResult = struct {
    streamStep: StreamStep,
    refMap: RefMap,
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

    pub fn accept(self: FilterStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        for (self.predicates) |pred| {
            const p = (try resolvePrimitiveValue(io, line_allocator, refMap, line, pred)).toBool();

            if (!p) {
                return true;
            }
        }

        return try self.next.accept(io, line_allocator, refMap, line);
    }

    pub fn reset(self: *FilterStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        try self.next.reset(io, line_allocator);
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

    pub fn accept(self: *SkipStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.skipCount > 0) {
            self.skipCount -= 1;
            return true;
        } else {
            return try self.next.accept(io, line_allocator, refMap, line);
        }
    }
    pub fn reset(self: *SkipStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        try self.next.reset(io, line_allocator);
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

    pub fn accept(self: *FirstStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        if (self.count > 0) {
            self.count -= 1;
            return try self.next.accept(io, line_allocator, refMap, line);
        } else {
            return false;
        }
    }

    pub fn reset(self: *FirstStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        try self.next.reset(io, line_allocator);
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

        var acc = try programAllocator.alloc([]u8, argList[0].scopeDefs.len);
        var views = try programAllocator.alloc([]u8, argList[0].scopeDefs.len);

        for (argList[0].scopeDefs, 0..) |_, i| {
            acc[i] = try programAllocator.alloc(u8, 1024);
            views[i] = acc[i][0..0];
        }

        const ret = try programAllocator.create(StreamStep);
        ret.* = .{ .let = LetStep{
            .next = nextStep,
            .scopeDefs = argList[0].scopeDefs,
        } };
        return ret;
    }

    pub fn accept(self: *LetStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var outrefs = try line_allocator.alloc(RefMap, self.scopeDefs.len);
        var outLine = try line_allocator.alloc([]const u8, self.scopeDefs.len);
        for (self.scopeDefs, 0..) |sd, i| {
            outrefs[i] = RefMap{ .name = sd.sym, .offset = @intCast(i) };
            const p = try resolveCharsValue(io, line_allocator, refMap, line, sd.node);
            outLine[i] = p;
        }

        return self.next.accept(io, line_allocator, outrefs, outLine);
    }

    pub fn reset(self: *LetStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        try self.next.reset(io, line_allocator);
    }
};

pub const SortStep = struct {
    next: *StreamStep,
    sortBy: AstNode,
    programAllocator: Allocator,
    bufferedInput: ArrayList(SortStorage),

    const SortStorage = struct {
        refMap: []const RefMap,
        line: [][]const u8,
    };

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
            .bufferedInput = ArrayList(SortStorage).empty,
        } };
        return ret;
    }

    pub fn accept(self: *SortStep, _: std.Io, _: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var lineBuff = try self.programAllocator.alloc([]const u8, line.len);

        for (line, 0..) |itm, i| {
            //Copy lineData to program Arena
            const newItm = try self.programAllocator.alloc(u8, itm.len);
            std.mem.copyForwards(u8, newItm, line[i]);
            lineBuff[i] = newItm;
        }

        const ss = SortStorage{
            .refMap = try self.programAllocator.dupe(RefMap, refMap),
            .line = lineBuff,
        };

        try self.bufferedInput.append(self.programAllocator, ss);

        return true; // self.next.accept(io, line_allocator, outrefs, outLine);
    }

    fn sortFun(_: void, a: SortRef, b: SortRef) bool {
        return std.mem.lessThan(u8, a.value, b.value);
    }

    pub fn reset(self: *SortStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        var sortRefs = try line_allocator.alloc(SortRef, self.bufferedInput.items.len);
        for (self.bufferedInput.items, 0..) |b, i| {
            const sortVal = try resolveCharsValue(io, line_allocator, b.refMap, b.line, self.sortBy);
            sortRefs[i] = SortRef{
                .value = sortVal,
                .index = i,
            };
        }
        std.sort.block(SortRef, sortRefs, {}, sortFun);
        for (sortRefs) |s| {
            const i = self.bufferedInput.items[s.index];
            if (!try self.next.accept(io, line_allocator, i.refMap, i.line)) {
                break;
            }
        }
        try self.next.reset(io, line_allocator);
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

    pub fn accept(self: *ReduceStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        for (self.scopeDefs, 0..) |pred, i| {
            var p: []const u8 = undefined;
            if (self.views[i].len > 0) {
                const fun = pred.node.fun;
                const newArgs = try line_allocator.alloc(AstNode, fun.args.len + 1);
                for (fun.args, 0..) |a, ai| {
                    newArgs[ai] = a;
                }
                newArgs[newArgs.len - 1] = runtime.AstNode{ .chars = self.views[i] };
                const res = try fun.impl(io, line_allocator, refMap, line, newArgs);
                p = try res.toChars(line_allocator);
            } else {
                p = try resolveCharsValue(io, line_allocator, refMap, line, pred.node);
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

    pub fn reset(self: *ReduceStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        var outrefs = try line_allocator.alloc(RefMap, self.scopeDefs.len);

        for (self.scopeDefs, 0..) |sd, i| {
            outrefs[i] = RefMap{ .name = sd.sym, .offset = @intCast(i) };
        }
        _ = try self.next.accept(io, line_allocator, outrefs, self.views);
        try self.next.reset(io, line_allocator);
    }
};

pub const EvalStep = struct {
    next: *StreamStep,
    expressions: []const AstNode,

    pub fn accept(self: EvalStep, io: std.Io, line_allocator: Allocator, refMap: []const RefMap, line: [][]const u8) DestructError!bool {
        var ret = ArrayList([]const u8).empty;
        for (self.expressions) |pred| {
            const p = try resolveCharsValue(io, line_allocator, refMap, line, pred);

            try ret.append(line_allocator, p);
        }

        return try self.next.accept(io, line_allocator, refMap, ret.items);
    }
    pub fn reset(self: *EvalStep, io: std.Io, line_allocator: Allocator) DestructError!void {
        try self.next.reset(io, line_allocator);
    }
};

pub const SystemOutStep = struct {
    writer: std.Io.File,

    pub fn accept(self: SystemOutStep, io: std.Io, line: [][]const u8) DestructError!bool {
        for (line, 0..) |o, i| {
            if (i != 0) {
                try self.write(io, " ");
            }
            try self.write(io, o);
        }
        try self.write(io, "\n");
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
    pub fn reset(_: *SystemOutStep, _: std.Io) DestructError!void {}
};

pub const ExecStep = struct {
    allocator: Allocator,
    cmd: []const u8,

    pub fn accept(self: ExecStep, io: std.Io, line: [][]const u8) !bool {
        var cmdLine = ArrayList([]const u8).empty;
        try cmdLine.append(self.allocator, self.cmd);
        try cmdLine.appendSlice(self.allocator, line);
        var child = std.process.spawn(io, .{ .argv = cmdLine.items }) catch {
            std.debug.print("Failed to execute '{s}'\n", .{self.cmd});
            std.process.exit(1);
        };
        defer child.kill(io);
        _ = child.wait(io) catch {
            std.debug.print("Failed to execute '{s}'\n", .{self.cmd});
            std.process.exit(1);
        };
        return true;
    }

    pub fn reset(_: *ExecStep, _: std.Io) DestructError!void {}
};

pub const CollectStep = struct {
    allocator: Allocator,
    items: ArrayList([][]const u8),

    pub fn accept(self: *CollectStep, _: std.Io, line: [][]const u8) !bool {
        try self.items.append(self.allocator, line);
        return true;
    }
    pub fn reset(_: *CollectStep, _: std.Io) DestructError!void {}
};
