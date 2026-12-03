const std = @import("std");
const expect = @import("std").testing.expect;
const ArrayList = std.ArrayList;
const Allocator = std.mem.Allocator;

const builtin = @import("./builtin.zig");
const runtime = @import("./runtime.zig");
const parser = @import("./parser.zig");
const streamstep = @import("./streamstep.zig");
const compile = parser.compile;
const DestructError = runtime.DestructError;
const Program = parser.Program;
const AstFun = runtime.AstFun;
const AstNode = runtime.AstNode;
const resolveCharsValue = runtime.resolveCharsValue;

//Set to true for debug output
const debug = false;
const VERSION = @embedFile("VERSION.txt");
const HELP = @embedFile("HELP.txt");

fn isWhitespace(c: u8) bool {
    return std.ascii.isWhitespace(c);
}

//Space Separated String
const SssMode = enum { START, WORD };

const DelimiterType = enum { ws, chr, seq };

fn splitInput(allocator: Allocator, input: []const u8) ![][]const u8 {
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

fn splitSegments(allocator: Allocator, segments: []const runtime.SegmentNode, input: []const u8) ![][]const u8 {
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

fn execLine(io: std.Io, allocator: Allocator, program: Program, line: [][]const u8) !ArrayList([]const u8) {
    var ret = ArrayList([]const u8).empty;

    for (program.ex.items) |ex| {
        try ret.append(allocator, try resolveCharsValue(io, allocator, program.refMap, line, ex));
    }

    return ret;
}

fn runProgram(io: std.Io, programAllocator: Allocator, src: []const u8, exe: ?[]const u8) !void {

    //Allocator used for each line of input
    var lineArena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const lineAllocator = lineArena.allocator();
    defer lineArena.deinit();

    //Read system in
    var stdin_buffer: [4 * 1024 * 1024]u8 = undefined;
    var stdin_reader = std.Io.File.stdin().reader(io, &stdin_buffer);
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
        const maybe_in = stdin.takeDelimiter('\n') catch |err| return err;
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

        const cont = pgm.stream.accept(io, lineAllocator, pgm.refMap, splatInput) catch |err| {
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

    try pgm.stream.reset(io, lineAllocator);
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

    try runProgram(io, allocator, src, exe);
}

// Segment input tests
// ====================================================
test "segment.input.single.mid" {
    const input = "0123456789";
    const src = "'01{a}456789' a";
    const expectedOutput = [_][]const u8{"23"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.single.start" {
    const input = "0123456789";
    const src = "'{a}23456789' a";
    const expectedOutput = [_][]const u8{"01"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.single.end" {
    const input = "0123456789";
    const src = "'01234567{a}' a";
    const expectedOutput = [_][]const u8{"89"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.single.all" {
    const input = "0123456789";
    const src = "'{a}' a";
    const expectedOutput = [_][]const u8{"0123456789"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.double.all" {
    const input = "0123456789";
    const src = "'{a}3456{b}9' a b";
    const expectedOutput = [_][]const u8{ "012", "78" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.double.skip" {
    const input = "0123456789";
    const src = "'{_}3456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.input.tripple.skip" {
    const input = "0123456789";
    const src = "'{_}3{_}6{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.escape" {
    const input = "01\"23456789";
    const src = "'01\\\"23456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.escape.tab" {
    const input = "01\t23456789";
    const src = "'01\\t23456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.escape.tab2" {
    const input = "aa\tbb\tcc";
    const src = "'{a}\\t{b}\\t{c}' a b c";
    const expectedOutput = [_][]const u8{ "aa", "bb", "cc" };
    try quickTest(src, input, expectedOutput[0..]);
}

// Positional testing
// ==========================================================
test "Ellipsis and string interpolation" {
    const src = "[ one ... two ]   two ' '  'says {one} aswell' ";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "malte", " ", "says hello aswell" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Ellipsis and string interpolation2" {
    const src = "[ one ... two ] two ' says {one} aswell' ";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "malte", " says hello aswell" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Ellipsis 2 args" {
    const src = "[ one ... two ] one two";
    const input = "AA BB";
    const expectedOutput = [_][]const u8{ "AA", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Ellipsis 4 args" {
    const src = "[ one two ... three four ] one two three four";
    const input = "AA BB xx CC DD";
    const expectedOutput = [_][]const u8{ "AA", "BB", "CC", "DD" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Leading Ellipsis" {
    const src = "[ ... one two ] one two";
    const input = "AA BB";
    const expectedOutput = [_][]const u8{ "AA", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Param skipping" {
    const src = "[ one ... _ two ]   one two";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "hello", "malte" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Param skipping 2" {
    const src = "[ one _  _ two ] one two";
    const input = "aa bb cc dd";
    const expectedOutput = [_][]const u8{ "aa", "dd" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Escaping characters" {
    const src = "[ one _  _ ] one 'look \\'at\\' me'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{ "aa", "look 'at' me" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Escaping characters2" {
    const src = "[ one _  _ ] one 'look \\'at\\' me'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{ "aa", "look 'at' me" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Escaping characters3" {
    const src = "[_] str('\\t' 't')";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"\tt"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string.interpolation.oneone" {
    const src = "[ one _  _ ] '{one}-{one}'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"aa-aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string.interpolation.last" {
    const src = "[ one ] '{one}' one";
    const input = "aa";
    const expectedOutput = [_][]const u8{ "aa", "aa" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "string.interpolation.escapeqt" {
    const src = "[ one ] '{one}\\'' one";
    const input = "aa";
    const expectedOutput = [_][]const u8{ "aa'", "aa" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "string.interpolation.escapeleadingcurly" {
    const src = "[a] '\\{{a}'";
    const input = "aa";
    const expectedOutput = [_][]const u8{"{aa"};
    try quickTest(src, input, expectedOutput[0..]);
}
test "String nested interpolation" {
    const src = "[ one ] upper('{one}')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "String nested interpolation2" {
    const src = "[ one ] upper('{upper(one)}')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "String nested interpolation3" {
    const src = "[ one ] upper('{ upper( one ) }')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "String interpolation with spaces" {
    const src = "[ one _  _ ] '{ one}-{one }'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"aa-aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

//=========================================================================
// Streams

test "stream.filter.match" {
    const src = "[a].filter(a.startsWith('a')) a";
    const input = "aa";

    const expectedOutput = [_][]const u8{"aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream.let" {
    const src = "[a].let([b=a.upper()]) b";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream.let2" {
    const src = "[a].let([ b = a.upper() c = a]) '{b}{c}'";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AAaa"};
    try quickTest(src, input, expectedOutput[0..]);
}
test "stream.reduce.max" {
    const src = "[a].reduce([b=a.max()]) b";
    const input = [_][]const u8{ "bb", "aa" };

    const expectedOutput = [_][]const u8{"bb"};
    try quickMultiTest(src, input[0..], expectedOutput[0..]);
}

test "stream.reduce.min" {
    const src = "[a].reduce([b=a.min()]) b";
    const input = [_][]const u8{ "bb", "aa" };

    const expectedOutput = [_][]const u8{"aa"};
    try quickMultiTest(src, input[0..], expectedOutput[0..]);
}
// test "stream.group" {
//     const src = "[a b].group(a [b=first(a) c=max(b)]) b c";
//     const input = "aa bb\naa\ncc";

//     const expectedOutput = [_][]const u8{ "aa", "cc" };
//     try quickTest(src, input, expectedOutput[0..]);
// }
//=========================================================================
// Functions

test "function.upper.1" {
    const src = "[ one two ] one.upper() two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function.upper.2" {
    const src = "[ one two ] one upper(two)";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "aa", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function first" {
    const src = "[ one two ] one.first(2) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "aa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function first larger than input" {
    const src = "[ one two ] one.first(100) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "aaaa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function chaining" {
    const src = "[ one two ] one.first(2).upper() two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function chaining 3x" {
    const src = "[ one two ] first(one 2).upper().upper()";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function chaining 4x" {
    const src = "[ one two ] one.first(2).rpad(4 two.first(2))";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"aabb"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function nested" {
    const src = "[ one two ] first(upper(one) 2) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function nested 2" {
    const src = "[ one two ] if(one.startsWith('b') '' first(one 2)).upper()";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function.nested.3" {
    const src = "[ one two ] if(one.startsWith('b') one.first(2) one).upper()";
    const input = "aaaa bbbb";
    const expectedOutput = [_][]const u8{"AAAA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function.chaining.5" {
    const src = "[ one two ] one.upper().first(1)";
    const input = "aaaa bbbb";
    const expectedOutput = [_][]const u8{"A"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function in string" {
    const src = "[ one two ] 'a{one.upper()}a' two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "aAAa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function string as arg" {
    const src = "[ _ two ] upper('a') two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "A", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "Function string as arg spaces" {
    const src = "[ _ two ] upper( 'a' ) two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "A", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}
//==========================================================================
// Fails

test "Fail on missing input" {
    const src = "[ one two three] one two three";
    const input = "aa bb";
    try failTest(src, input, DestructError.missing_input);
}

test "fail.ellipsis.empty.input" {
    const src = "[ ... one ] one";
    const input = "";
    try failTest(src, input, DestructError.missing_input);
}

test "Fail on non alpha ref" {
    const src = "[ one two 3hree] one two three";
    try failCompile(src, DestructError.ref_non_alpha);
}
//In this case aa can be seen as both the first and last element
//So this program is correct in a way :D
//test "Fail on missing input with elipse" {
//  const src = "[ one ... two] one two";
//  const input = "aa";
//  try failTest(src, input, DestructError.missing_input);
//}

test "Fail on underscore ref" {
    const src = "[ one _ two ] one _";
    const input = "aa bb cc";
    try failTest(src, input, DestructError.unexpected_char);
}

test "Fail on missing paren in stream" {
    const src = "[ one _ two ].filter(eq(one.upper() 'AA') one";
    try failCompile(src, DestructError.unexpected_char);
}

// Regression tests for crash paths
// ==========================================================

test "function.rpad.empty.filler" {
    const src = "[a] a.rpad(5 '')";
    const input = "hi";
    const expectedOutput = [_][]const u8{"hi"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function.lpad.empty.filler" {
    const src = "[a] a.lpad(5 '')";
    const input = "hi";
    const expectedOutput = [_][]const u8{"hi"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function.replace.empty.needle" {
    const src = "[a] a.replace('' 'x')";
    const input = "aaaa";
    const expectedOutput = [_][]const u8{"aaaa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream.reduce.non.function" {
    const src = "[a].reduce([b=a]) b";
    try failCompile(src, DestructError.unexpected_char);
}

test "stream.reduce.long.line" {
    var long_buf: [2000]u8 = undefined;
    @memset(long_buf[0..], 'a');
    const long = long_buf[0..];
    const src = "[a].reduce([b=a.max()]) b";
    const inputs = [_][]const u8{long};
    const expectedOutput = [_][]const u8{long};
    try quickMultiTest(src, inputs[0..], expectedOutput[0..]);
}

test "stream.sort.after.let" {
    const src = "[a].let([b=a.upper()]).sort(b) b";
    const inputs = [_][]const u8{ "b", "a" };
    const expectedOutput = [_][]const u8{"A"};
    try quickMultiTest(src, inputs[0..], expectedOutput[0..]);
}

test "input.crlf" {
    const src = "[a b] b";
    const input = "a b\r";
    const expectedOutput = [_][]const u8{"b"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment.trailing.underscore" {
    const src = "'foo{a}' a";
    const input = "foo_";
    const expectedOutput = [_][]const u8{"_"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "fail.unterminated.positional" {
    const src = "[a b";
    try failCompile(src, DestructError.unexpected_char);
}

test "fail.unterminated.segment" {
    const src = "'foo{a}";
    try failCompile(src, DestructError.unexpected_char);
}

fn soutStream() streamstep.StreamStep {
    const stdout = std.Io.File.stdout();
    return streamstep.StreamStep{ .systemOut = streamstep.SystemOutStep{ .writer = stdout } };
}

fn failTest(src: []const u8, input: []const u8, expected_error: DestructError) !void {
    var gpa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const allocator = gpa.allocator();
    defer gpa.deinit();

    var streamStep: streamstep.StreamStep = soutStream();
    const pgm = compile(allocator, src, &streamStep) catch |err| {
        try expect(err == expected_error);
        return;
    };
    const splatInput = try splitInput(allocator, input);

    _ = execLine(std.testing.io, allocator, pgm, splatInput) catch |err| {
        try expect(err == expected_error);
        return;
    };

    return error.NotSame; //TODO: Change this error
}

fn failCompile(src: []const u8, expected_error: DestructError) !void {
    var gpa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const allocator = gpa.allocator();
    defer gpa.deinit();

    var streamStep: streamstep.StreamStep = soutStream();
    _ = compile(allocator, src, &streamStep) catch |err| {
        expect(err == expected_error) catch |e| {
            std.debug.print("Expected: {any} but got: {any}\n", .{ expected_error, err });
            return e;
        };
        return;
    };

    return error.NotSame; //TODO: Change this error
}

test "comp2 test" {
    var gpa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const allocator = gpa.allocator();
    defer gpa.deinit();
    const src = "[ one _ two ] 'strings baby' one two";

    const input = "aa bb cc";
    const splatInput = try splitInput(allocator, input);
    var streamStep: streamstep.StreamStep = soutStream();
    const pgm = try compile(allocator, src, &streamStep);
    const ret = try execLine(std.testing.io, allocator, pgm, splatInput);
    const expected = [_][]const u8{ "strings baby", "aa", "cc" };
    try assertStrSlice(ret.items, expected[0..]);
}

test "comp3 test" {
    var gpa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const allocator = gpa.allocator();
    defer gpa.deinit();
    const src = "[one _ two ] one 'strings {two}'";

    const input = "aa bb cc";
    const splatInput = try splitInput(allocator, input);
    var streamStep: streamstep.StreamStep = soutStream();
    const pgm = try compile(allocator, src, &streamStep);
    const ret = try execLine(std.testing.io, allocator, pgm, splatInput);
    const expected = [_][]const u8{ "aa", "strings cc" };
    try assertStrSlice(ret.items, expected[0..]);
}

fn quickTest(src: []const u8, input: []const u8, expected: []const []const u8) !void {
    const inputs = [_][]const u8{input};
    try quickMultiTest(src, inputs[0..], expected);
}

fn quickMultiTest(src: []const u8, inputs: []const []const u8, expected: []const []const u8) !void {
    //std.debug.print("\n", .{});
    var gpa = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    const allocator = gpa.allocator();
    defer gpa.deinit();

    var colStep = streamstep.StreamStep{
        .collect = streamstep.CollectStep{
            .allocator = allocator,
            .items = std.ArrayList([][]const u8).empty,
        },
    };

    const pgm = try compile(allocator, src, &colStep);
    for (inputs) |input| {
        const splatInput = switch (pgm.input) {
            .positional => try splitInput(allocator, input),
            .segments => try splitSegments(allocator, pgm.input.segments, input),
        };
        _ = try pgm.stream.accept(std.testing.io, allocator, pgm.refMap, splatInput);
    }
    try pgm.stream.reset(std.testing.io, allocator);
    const ret = colStep.collect.items.items[0];
    try assertStrSlice(ret, expected[0..]);
}

fn assertStrSlice(a: [][]const u8, b: []const []const u8) error{NotSame}!void {
    if (cmpStrSlice(a, b)) {
        return;
    } else {
        return error.NotSame;
    }
}

//TODO: use some test method here
fn cmpStrSlice(a: [][]const u8, b: []const []const u8) bool {
    if (a.len != b.len) {
        std.debug.print("These ar not the same len  {any} {any}\n", .{ a.len, b.len });
        return false;
    }

    for (a, 0..) |_, i| {
        if (!std.mem.eql(u8, a[i], b[i])) {
            std.debug.print("These are not eq: '{s}' '{s}' \n", .{ a[i], b[i] });
            return false;
        }
    }

    return true;
}
