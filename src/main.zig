const std = @import("std");
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const runtime = @import("./runtime.zig");
const parser = @import("./parser.zig");
const streamstep = @import("./streamstep.zig");
const compile = parser.compile;
const DestructError = runtime.DestructError;
const Program = parser.Program;

//Set to true for debug output
const debug = false;
const VERSION = @embedFile("VERSION.txt");
const HELP = @embedFile("HELP.txt");

fn isWhitespace(c: u8) bool {
    return std.ascii.isWhitespace(c);
}

//Space Separated String
const SssMode = enum { START, WORD };

pub fn splitInput(allocator: Allocator, input: []const u8) ![][]const u8 {
    var ret = ArrayList([]const u8).empty;
    var startPos: usize = 0;
    var mode = SssMode.START;

    for (input, 0..) |c, i| {
        switch (mode) {
            SssMode.START => {
                if (!isWhitespace(c)) {
                    mode = SssMode.WORD;
                    startPos = i;
                }
            },
            SssMode.WORD => {
                if (isWhitespace(c)) {
                    mode = SssMode.START;
                    try ret.append(allocator, input[startPos..i]);
                }
            },
        }
    }

    if (mode == SssMode.WORD) {
        try ret.append(allocator, input[startPos..]);
    }
    return ret.items;
}

pub fn splitSegments(allocator: Allocator, segments: []const runtime.SegmentNode, input: []const u8) ![][]const u8 {
    var ret = ArrayList([]const u8).empty;
    var start: usize = 0;

    var wasRef = false;
    var lastRef: []const u8 = "";

    for (segments) |seg| {
        switch (seg) {
            .chars => {
                if (debug) {
                    std.debug.print("Entry: '{any}' Chars '{s}'\n", .{ start, seg.chars });
                }
                const cIndex = std.mem.indexOf(u8, input[start..], seg.chars) orelse return DestructError.missing_input;
                const inSlice = input[start..(start + cIndex)];
                if (wasRef) {
                    try ret.append(allocator, inSlice);
                    if (debug) {
                        std.debug.print("Was Ref:{any} {any} {s}\n", .{ start, cIndex, input[start..(start + cIndex)] });
                    }
                }
                start = start + cIndex + seg.chars.len;
                if (debug) {
                    std.debug.print("Chars Start:{any} {s}\n", .{ start, seg.chars });
                }
                wasRef = false;
            },
            .ref => {
                if (debug) {
                    std.debug.print("Ref: '{s}' \n", .{seg.ref});
                }
                wasRef = true;
                lastRef = seg.ref;
            },
        }
    }

    const inSlice = input[start..];
    if (wasRef and !std.mem.eql(u8, "_", lastRef)) {
        try ret.append(allocator, inSlice);
        if (debug) {
            std.debug.print("Trailing ref Ref: {any} {s}\n", .{ start, inSlice });
        }
    }

    return ret.items;
}

fn runProgram(ctx: *const runtime.Context, programAllocator: Allocator, src: []const u8, exe: ?[]const u8) !void {

    //Allocator used for each line of input
    var lineArena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const lineAllocator = lineArena.allocator();
    defer lineArena.deinit();

    //Read system in
    var stdin_buffer: [4 * 1024 * 1024]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(ctx.io, &stdin_buffer);
    var stdin = &stdin_reader.interface;

    const stdout = std.Io.File.stdout();

    var stream: streamstep.StreamStep = if (exe) |ex|
        streamstep.StreamStep{ .exec = streamstep.ExecStep{ .allocator = lineAllocator, .cmd = ex } }
    else
        streamstep.StreamStep{ .systemOut = streamstep.SystemOutStep{ .writer = stdout } };

    const pgm = compile(programAllocator, src, &stream) catch {
        std.process.exit(1);
    };

    while (true) {
        const maybe_in = stdin.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => {
                std.debug.print("Input line is over 4 MiB; skipping it\n", .{});
                _ = stdin.discardDelimiterInclusive('\n') catch |discard_err| switch (discard_err) {
                    error.EndOfStream => break,
                    else => return discard_err,
                };
                _ = lineArena.reset(std.heap.ArenaAllocator.ResetMode.retain_capacity);
                continue;
            },
            error.ReadFailed => return err,
        };
        const in = maybe_in orelse break;
        //TODO: Get rid of repetative code here
        const splatInput = switch (pgm.input) {
            .positional => splitInput(lineAllocator, in),
            .segments => splitSegments(lineAllocator, pgm.input.segments, in),
        } catch |err| {
            if (err == DestructError.missing_input) {
                if (debug) {
                    std.debug.print("Missing input!\n", .{});
                }
                _ = lineArena.reset(std.heap.ArenaAllocator.ResetMode.retain_capacity);
                // input = try stdin.takeDelimiterExclusive('\n');
                continue;
            } else {
                return err;
            }
        };

        const cont = pgm.stream.accept(ctx, lineAllocator, pgm.refMap, splatInput) catch |err| {
            if (err == DestructError.missing_input) {
                if (debug) {
                    std.debug.print("Missing input!\n", .{});
                }
                _ = lineArena.reset(std.heap.ArenaAllocator.ResetMode.retain_capacity);
                // input = try stdin.takeDelimiterExclusive('\n');
                continue;
            } else if (err == DestructError.StreamClosed) {
                break;
            } else {
                return err;
            }
        };
        _ = lineArena.reset(std.heap.ArenaAllocator.ResetMode.retain_capacity);
        if (!cont) {
            break;
        }
        // input = try stdin.takeDelimiterExclusive('\n');
    }

    try pgm.stream.reset(ctx, lineAllocator);
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const allocator = init.arena.allocator();

    //Process args
    const args = try init.minimal.args.toSlice(allocator);
    if (debug) {
        for (args) |a| {
            std.debug.print("arg: {s}\n", .{a});
        }
    }

    if ((args.len < 2) or (args.len > 3)) {
        std.debug.print("dstr version: {s}\n", .{VERSION});
        std.debug.print("{s}\n", .{HELP});

        std.process.exit(1);
    }
    const src = args[1];
    const exe = if (args.len == 3) args[2] else null;

    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = io, .environ_map = init.environ_map, .file_cache = &file_cache };

    runProgram(&ctx, allocator, src, exe) catch |err| {
        std.debug.print("error: {s}\n", .{@errorName(err)});
        std.process.exit(1);
    };
}
