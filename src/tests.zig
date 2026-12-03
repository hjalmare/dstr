const std = @import("std");
const expect = std.testing.expect;
const Allocator = std.mem.Allocator;

const main = @import("main.zig");
const parser = @import("parser.zig");
const runtime = @import("runtime.zig");
const streamstep = @import("streamstep.zig");
const builtin = @import("builtin.zig");

const compile = parser.compile;
const DestructError = runtime.DestructError;
const splitInput = main.splitInput;
const splitSegments = main.splitSegments;

// ============================================================================
// Test helpers
// ============================================================================

fn collectStream(allocator: Allocator) streamstep.StreamStep {
    return .{ .collect = .{ .allocator = allocator, .items = std.ArrayList([][]const u8).empty } };
}

fn runCollect(ctx: *const runtime.Context, allocator: Allocator, src: []const u8, inputs: []const []const u8) ![]const []const []const u8 {
    var colStep = collectStream(allocator);
    const pgm = try compile(allocator, src, &colStep);
    for (inputs) |input| {
        const splatInput = switch (pgm.input) {
            .positional => try splitInput(allocator, input),
            .segments => try splitSegments(allocator, pgm.input.segments, input),
        };
        _ = try pgm.stream.accept(ctx, allocator, pgm.refMap, splatInput);
    }
    try pgm.stream.reset(ctx, allocator);
    return colStep.collect.items.items;
}

fn runCollectSkip(ctx: *const runtime.Context, allocator: Allocator, src: []const u8, inputs: []const []const u8) ![]const []const []const u8 {
    var colStep = collectStream(allocator);
    const pgm = try compile(allocator, src, &colStep);
    for (inputs) |input| {
        const splatInput = switch (pgm.input) {
            .positional => try splitInput(allocator, input),
            .segments => try splitSegments(allocator, pgm.input.segments, input),
        };
        _ = pgm.stream.accept(ctx, allocator, pgm.refMap, splatInput) catch |err| {
            if (err == DestructError.missing_input) continue;
            return err;
        };
    }
    try pgm.stream.reset(ctx, allocator);
    return colStep.collect.items.items;
}

fn quickTest(src: []const u8, input: []const u8, expected: []const []const u8) !void {
    const inputs = [_][]const u8{input};
    try quickMultiTest(src, inputs[0..], expected);
}

fn quickTestEnv(src: []const u8, input: []const u8, expected: []const []const u8, name: []const u8, value: []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var environ_map: std.process.Environ.Map = .init(allocator);
    defer environ_map.deinit();
    try environ_map.put(name, value);

    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = std.testing.io, .environ_map = &environ_map, .file_cache = &file_cache };

    const inputs = [_][]const u8{input};
    const lines = try runCollect(&ctx, allocator, src, inputs[0..]);
    try std.testing.expectEqualDeep(expected, lines[0]);
}

fn quickMultiTest(src: []const u8, inputs: []const []const u8, expected: []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var environ_map: std.process.Environ.Map = .init(allocator);
    defer environ_map.deinit();
    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = std.testing.io, .environ_map = &environ_map, .file_cache = &file_cache };

    const lines = try runCollect(&ctx, allocator, src, inputs);
    try std.testing.expectEqualDeep(expected, lines[0]);
}

fn quickMultiTestSkip(src: []const u8, inputs: []const []const u8, expected: []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var environ_map: std.process.Environ.Map = .init(allocator);
    defer environ_map.deinit();
    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = std.testing.io, .environ_map = &environ_map, .file_cache = &file_cache };

    const lines = try runCollectSkip(&ctx, allocator, src, inputs);
    try std.testing.expectEqualDeep(expected, lines[0]);
}

fn quickMultiTestAll(src: []const u8, inputs: []const []const u8, expected: []const []const []const u8) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var environ_map: std.process.Environ.Map = .init(allocator);
    defer environ_map.deinit();
    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = std.testing.io, .environ_map = &environ_map, .file_cache = &file_cache };

    const lines = try runCollect(&ctx, allocator, src, inputs);
    try std.testing.expectEqual(expected.len, lines.len);
    for (expected, lines) |exp, line| {
        try std.testing.expectEqualDeep(exp, line);
    }
}

fn failTest(src: []const u8, input: []const u8, expected_error: DestructError) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var environ_map: std.process.Environ.Map = .init(allocator);
    defer environ_map.deinit();
    var file_cache = runtime.FileCache.init(allocator);
    defer file_cache.deinit();
    const ctx = runtime.Context{ .io = std.testing.io, .environ_map = &environ_map, .file_cache = &file_cache };

    const inputs = [_][]const u8{input};
    _ = runCollect(&ctx, allocator, src, inputs[0..]) catch |err| {
        try std.testing.expectEqual(expected_error, err);
        return;
    };

    return error.NotSame; //TODO: Change this error
}

fn failCompile(src: []const u8, expected_error: DestructError) !void {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var colStep = collectStream(allocator);
    try std.testing.expectError(expected_error, compile(allocator, src, &colStep));
}

// ============================================================================
// Template (segment) input
// ============================================================================

test "segment: single field in the middle" {
    const input = "0123456789";
    const src = "'01{a}456789' a";
    const expectedOutput = [_][]const u8{"23"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: single field at the start" {
    const input = "0123456789";
    const src = "'{a}23456789' a";
    const expectedOutput = [_][]const u8{"01"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: single field at the end" {
    const input = "0123456789";
    const src = "'01234567{a}' a";
    const expectedOutput = [_][]const u8{"89"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: single field spans all input" {
    const input = "0123456789";
    const src = "'{a}' a";
    const expectedOutput = [_][]const u8{"0123456789"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: two fields" {
    const input = "0123456789";
    const src = "'{a}3456{b}9' a b";
    const expectedOutput = [_][]const u8{ "012", "78" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: no space before output" {
    const input = "aa";
    const src = "'{a}'a";
    const expectedOutput = [_][]const u8{"aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: no space before output" {
    const input = "aa";
    const src = "[a]a";
    const expectedOutput = [_][]const u8{"aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: skip with underscore" {
    const input = "0123456789";
    const src = "'{_}3456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: skip multiple with underscores" {
    const input = "0123456789";
    const src = "'{_}3{_}6{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: escaped quote" {
    const input = "01\"23456789";
    const src = "'01\\\"23456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: escaped tab" {
    const input = "01\t23456789";
    const src = "'01\\t23456{a}9' a";
    const expectedOutput = [_][]const u8{"78"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: escaped tabs separate fields" {
    const input = "aa\tbb\tcc";
    const src = "'{a}\\t{b}\\t{c}' a b c";
    const expectedOutput = [_][]const u8{ "aa", "bb", "cc" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "segment: trailing field value is underscore" {
    const src = "'foo{a}' a";
    const input = "foo_";
    const expectedOutput = [_][]const u8{"_"};
    try quickTest(src, input, expectedOutput[0..]);
}

// ============================================================================
// Positional input
// ============================================================================

test "positional: ellipsis with string interpolation" {
    const src = "[ one ... two ]   two ' '  'says {one} aswell' ";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "malte", " ", "says hello aswell" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: ellipsis with string interpolation and leading space" {
    const src = "[ one ... two ] two ' says {one} aswell' ";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "malte", " says hello aswell" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: ellipsis with two args" {
    const src = "[ one ... two ] one two";
    const input = "AA BB";
    const expectedOutput = [_][]const u8{ "AA", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: ellipsis with four args" {
    const src = "[ one two ... three four ] one two three four";
    const input = "AA BB xx CC DD";
    const expectedOutput = [_][]const u8{ "AA", "BB", "CC", "DD" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: leading ellipsis" {
    const src = "[ ... one two ] one two";
    const input = "AA BB";
    const expectedOutput = [_][]const u8{ "AA", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: skip with ellipsis" {
    const src = "[ one ... _ two ]   one two";
    const input = "hello a b c malte";
    const expectedOutput = [_][]const u8{ "hello", "malte" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: skip with underscores" {
    const src = "[ one _  _ two ] one two";
    const input = "aa bb cc dd";
    const expectedOutput = [_][]const u8{ "aa", "dd" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "positional: CRLF line" {
    const src = "[a b] b";
    const input = "a b\r";
    const expectedOutput = [_][]const u8{"b"};
    try quickTest(src, input, expectedOutput[0..]);
}

// ============================================================================
// String interpolation and escaping
// ============================================================================

test "string: escaped quotes" {
    const src = "[ one _  _ ] one 'look \\'at\\' me'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{ "aa", "look 'at' me" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: escaped tab" {
    const src = "[_] str('\\t' 't')";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"\tt"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: interpolation repeated field" {
    const src = "[ one _  _ ] '{one}-{one}'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"aa-aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: interpolation and field output" {
    const src = "[ one ] '{one}' one";
    const input = "aa";
    const expectedOutput = [_][]const u8{ "aa", "aa" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: escaped quote in interpolation" {
    const src = "[ one ] '{one}\\'' one";
    const input = "aa";
    const expectedOutput = [_][]const u8{ "aa'", "aa" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: escaped leading brace" {
    const src = "[a] '\\{{a}'";
    const input = "aa";
    const expectedOutput = [_][]const u8{"{aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: nested interpolation" {
    const src = "[ one ] upper('{one}')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: nested interpolation with function" {
    const src = "[ one ] upper('{upper(one)}')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: nested interpolation with spaces" {
    const src = "[ one ] upper('{ upper( one ) }')";
    const input = "aa";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "string: interpolation with spaces around field" {
    const src = "[ one _  _ ] '{ one}-{one }'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{"aa-aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

// ============================================================================
// Functions
// ============================================================================

test "function: upper with dot syntax" {
    const src = "[ one two ] one.upper() two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: upper with call syntax" {
    const src = "[ one two ] one upper(two)";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "aa", "BB" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: first" {
    const src = "[ one two ] one.first(2) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "aa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: first clamps to input length" {
    const src = "[ one two ] one.first(100) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "aaaa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: first negative" {
    const src = "[a] a.first(-1)";
    const input = "hi";
    try failTest(src, input, DestructError.exec_arg_error);
}

test "function: rpad negative" {
    const src = "[a] a.rpad(-1)";
    const input = "hi";
    try failTest(src, input, DestructError.exec_arg_error);
}

test "function: lpad negative" {
    const src = "[a] a.lpad(-1)";
    const input = "hi";
    try failTest(src, input, DestructError.exec_arg_error);
}

test "function: chained first and upper" {
    const src = "[ one two ] one.first(2).upper() two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: chained upper twice" {
    const src = "[ one two ] first(one 2).upper().upper()";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: chained first and rpad" {
    const src = "[ one two ] one.first(2).rpad(4 two.first(2))";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"aabb"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: nested first and upper" {
    const src = "[ one two ] first(upper(one) 2) two";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{ "AA", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: nested if and startsWith" {
    const src = "[ one two ] if(one.startsWith('b') '' first(one 2)).upper()";
    const input = "aaaa bb";
    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: nested if, first, and upper" {
    const src = "[ one two ] if(one.startsWith('b') one.first(2) one).upper()";
    const input = "aaaa bbbb";
    const expectedOutput = [_][]const u8{"AAAA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: chained upper and first" {
    const src = "[ one two ] one.upper().first(1)";
    const input = "aaaa bbbb";
    const expectedOutput = [_][]const u8{"A"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: call inside interpolation" {
    const src = "[ one two ] 'a{one.upper()}a' two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "aAAa", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: string argument" {
    const src = "[ _ two ] upper('a') two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "A", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: string argument with spaces" {
    const src = "[ _ two ] upper( 'a' ) two";
    const input = "aa bb";
    const expectedOutput = [_][]const u8{ "A", "bb" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: rpad with empty filler" {
    const src = "[a] a.rpad(5 '')";
    const input = "hi";
    const expectedOutput = [_][]const u8{"hi"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: lpad with empty filler" {
    const src = "[a] a.lpad(5 '')";
    const input = "hi";
    const expectedOutput = [_][]const u8{"hi"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: replace with empty needle" {
    const src = "[a] a.replace('' 'x')";
    const input = "aaaa";
    const expectedOutput = [_][]const u8{"aaaa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice middle" {
    const src = "[a] a.slice(1 3)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"bcd"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice to end" {
    const src = "[a] a.slice(2)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"cdef"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice negative start" {
    const src = "[a] a.slice(-2)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"ef"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice clamps length" {
    const src = "[a] a.slice(2 100)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"cdef"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice past end" {
    const src = "[a] a.slice(100)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{""};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: slice zero length" {
    const src = "[a] a.slice(1 0)";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{""};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: index found" {
    const src = "[a] a.index('cd')";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"2"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: index not found" {
    const src = "[a] a.index('zz')";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"-1"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: index empty needle" {
    const src = "[a] a.index('')";
    const input = "abcdef";
    const expectedOutput = [_][]const u8{"0"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: sum" {
    const src = "[a b] sum(a b)";
    const input = "2 3";
    const expectedOutput = [_][]const u8{"5"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: sum negative" {
    const src = "[a b] sum(a b)";
    const input = "-1 2";
    const expectedOutput = [_][]const u8{"1"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: sum no args" {
    const src = "[a] sum()";
    const input = "x";
    const expectedOutput = [_][]const u8{"0"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: sum non-numeric" {
    const src = "[a] sum(a)";
    const input = "x";
    try failTest(src, input, DestructError.InvalidCharacter);
}

test "function: repeat" {
    const src = "[a] a.repeat(3)";
    const input = "ab";
    const expectedOutput = [_][]const u8{"ababab"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: repeat zero" {
    const src = "[a] a.repeat(0)";
    const input = "ab";
    const expectedOutput = [_][]const u8{""};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: repeat empty value" {
    const src = "'{a}' a.repeat(2)";
    const input = "";
    const expectedOutput = [_][]const u8{""};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: env present" {
    const src = "[a] env('DSTR_TEST_VAR')";
    const input = "x";
    const expectedOutput = [_][]const u8{"value"};
    try quickTestEnv(src, input, expectedOutput[0..], "DSTR_TEST_VAR", "value");
}

test "function: env missing with default" {
    const src = "[a] env('DSTR_TEST_MISSING' 'fallback')";
    const input = "x";
    const expectedOutput = [_][]const u8{"fallback"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: env missing without default" {
    const src = "[a] env('DSTR_TEST_MISSING')";
    const input = "x";
    const expectedOutput = [_][]const u8{""};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: readFile" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "file.txt", .data = "hello" });

    const path = try tmp.dir.realPathFileAlloc(std.testing.io, "file.txt", allocator);
    const src = try std.fmt.allocPrint(allocator, "[a] readFile('{s}')", .{path});
    const input = "x";
    const expectedOutput = [_][]const u8{"hello"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: readFile missing" {
    const src = "[a] readFile('/definitely/not/here')";
    const input = "x";
    try failTest(src, input, DestructError.file_not_found);
}

test "function: readFile too long" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const big = try allocator.alloc(u8, builtin.max_file_size + 1);
    @memset(big, 'a');
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "big.txt", .data = big });

    const path = try tmp.dir.realPathFileAlloc(std.testing.io, "big.txt", allocator);
    const src = try std.fmt.allocPrint(allocator, "[a] readFile('{s}')", .{path});
    const input = "x";
    try failTest(src, input, DestructError.file_too_long);
}

test "file cache limit" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var cache = runtime.FileCache.init(allocator);
    defer cache.deinit();
    cache.max_bytes = 10;

    try std.testing.expect(try cache.put("a", "12345"));
    try std.testing.expect(try cache.put("b", "12345"));
    try std.testing.expect(!(try cache.put("c", "1")));
    try std.testing.expect(cache.get("a") != null);
    try std.testing.expect(cache.get("b") != null);
    try std.testing.expect(cache.get("c") == null);
}

test "function: cmd" {
    const src = "[a] cmd('echo' a)";
    const input = "hi";
    const expectedOutput = [_][]const u8{"hi"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "function: cmd failure" {
    const src = "[a] cmd('ls' '/nonexistent_dir_xyz')";
    const input = "x";
    try failTest(src, input, DestructError.invocation_error);
}

test "function: pipe failure" {
    const src = "[a] a.pipe('false')";
    const input = "x";
    try failTest(src, input, DestructError.invocation_error);
}

test "function: pipe large data" {
    const src = "[a] a.repeat(1000000).pipe('wc' '-c').trim()";
    const input = "x";
    const expectedOutput = [_][]const u8{"1000000"};
    try quickTest(src, input, expectedOutput[0..]);
}

// ============================================================================
// Streams
// ============================================================================

test "stream: filter match" {
    const src = "[a].filter(a.startsWith('a')) a";
    const input = "aa";

    const expectedOutput = [_][]const u8{"aa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream: let" {
    const src = "[a].let([b=a.upper()]) b";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream: let with multiple bindings" {
    const src = "[a].let([ b = a.upper() c = a]) '{b}{c}'";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AAaa"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream: let long name" {
    const src = "[a].let([hello=a.upper()]) hello";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "stream: let name with digit" {
    const src = "[a].let([b2=a.upper()]) b2";
    const input = "aa";

    const expectedOutput = [_][]const u8{"AA"};
    try quickTest(src, input, expectedOutput[0..]);
}

test "fail: let missing equals" {
    const src = "[a].let([b a]) b";
    try failCompile(src, DestructError.unexpected_char);
}

test "stream: reduce max" {
    const src = "[a].reduce([b=a.max()]) b";
    const input = [_][]const u8{ "bb", "aa" };

    const expectedOutput = [_][]const u8{"bb"};
    try quickMultiTest(src, input[0..], expectedOutput[0..]);
}

test "stream: reduce min" {
    const src = "[a].reduce([b=a.min()]) b";
    const input = [_][]const u8{ "bb", "aa" };

    const expectedOutput = [_][]const u8{"aa"};
    try quickMultiTest(src, input[0..], expectedOutput[0..]);
}

test "stream: reduce long name" {
    const src = "[a].reduce([total=a.max()]) total";
    const input = [_][]const u8{ "bb", "aa" };

    const expectedOutput = [_][]const u8{"bb"};
    try quickMultiTest(src, input[0..], expectedOutput[0..]);
}

test "stream: reduce long line" {
    var long_buf: [2000]u8 = undefined;
    @memset(long_buf[0..], 'a');
    const long = long_buf[0..];
    const src = "[a].reduce([b=a.max()]) b";
    const inputs = [_][]const u8{long};
    const expectedOutput = [_][]const u8{long};
    try quickMultiTest(src, inputs[0..], expectedOutput[0..]);
}

test "stream: sort after let" {
    const src = "[a].let([b=a.upper()]).sort(b) b";
    const inputs = [_][]const u8{ "b", "a" };
    const expectedOutput = [_][]const u8{"A"};
    try quickMultiTest(src, inputs[0..], expectedOutput[0..]);
}

test "stream: sort numbers" {
    const src = "[a].sort(a) a";
    const inputs = [_][]const u8{ "10", "9", "100" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"9"},
        &[_][]const u8{"10"},
        &[_][]const u8{"100"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: sort short line" {
    const src = "[a b].sort(a) b";
    const inputs = [_][]const u8{ "x", "a b" };
    const expectedOutput = [_][]const u8{"b"};
    try quickMultiTestSkip(src, inputs[0..], expectedOutput[0..]);
}

test "stream: tail short line" {
    const src = "[a b].tail(2) b";
    const inputs = [_][]const u8{ "x", "a b" };
    const expectedOutput = [_][]const u8{"b"};
    try quickMultiTestSkip(src, inputs[0..], expectedOutput[0..]);
}

test "stream: join short line" {
    const src = "[a b].join(',') joined";
    const inputs = [_][]const u8{ "x", "a b" };
    const expectedOutput = [_][]const u8{"x,a,b"};
    try quickMultiTestSkip(src, inputs[0..], expectedOutput[0..]);
}

test "stream: reduce short line" {
    const src = "[a b].reduce([c=b.max()]) c";
    const inputs = [_][]const u8{ "x", "a b" };
    const expectedOutput = [_][]const u8{"b"};
    try quickMultiTestSkip(src, inputs[0..], expectedOutput[0..]);
}

test "stream: tail" {
    const src = "[a].tail(2) a";
    const inputs = [_][]const u8{ "a", "b", "c", "d" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"c"},
        &[_][]const u8{"d"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: tail more than input" {
    const src = "[a].tail(10) a";
    const inputs = [_][]const u8{ "a", "b" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"a"},
        &[_][]const u8{"b"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: tail zero" {
    const src = "[a].tail(0) a";
    const inputs = [_][]const u8{ "a", "b" };
    const expectedOutput = [_][]const []const u8{};
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: uniq adjacent" {
    const src = "[a].uniq() a";
    const inputs = [_][]const u8{ "a", "a", "b", "b", "a" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"a"},
        &[_][]const u8{"b"},
        &[_][]const u8{"a"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: uniq key" {
    const src = "[a b].uniq(a) b";
    const inputs = [_][]const u8{ "x 1", "x 2", "y 3", "y 4" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"1"},
        &[_][]const u8{"3"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: uniq empty input" {
    const src = "[a].uniq() a";
    const inputs = [_][]const u8{};
    const expectedOutput = [_][]const []const u8{};
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: takeWhile" {
    const src = "[a].takeWhile(a.lt('c')) a";
    const inputs = [_][]const u8{ "a", "b", "c", "d" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"a"},
        &[_][]const u8{"b"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: takeWhile always true" {
    const src = "[a].takeWhile(a.lt('z')) a";
    const inputs = [_][]const u8{ "a", "b" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"a"},
        &[_][]const u8{"b"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: dropWhile" {
    const src = "[a].dropWhile(a.lt('c')) a";
    const inputs = [_][]const u8{ "a", "b", "c", "d" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"c"},
        &[_][]const u8{"d"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: dropWhile always false" {
    const src = "[a].dropWhile(a.lt('a')) a";
    const inputs = [_][]const u8{ "a", "b" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"a"},
        &[_][]const u8{"b"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: number" {
    const src = "[a].number() number a";
    const inputs = [_][]const u8{ "x", "y" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{ "1", "x" },
        &[_][]const u8{ "2", "y" },
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: number with fields" {
    const src = "[a b].number() number a b";
    const inputs = [_][]const u8{"x y"};
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{ "1", "x", "y" },
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: join" {
    const src = "[a].join(',') joined";
    const inputs = [_][]const u8{ "1", "2", "3" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"1,2,3"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: join empty input" {
    const src = "[a].join(',') joined";
    const inputs = [_][]const u8{};
    const expectedOutput = [_][]const []const u8{};
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: join single line" {
    const src = "[a].join(',') joined";
    const inputs = [_][]const u8{"x"};
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"x"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

test "stream: join multiple fields" {
    const src = "[a b].join('-') joined";
    const inputs = [_][]const u8{ "1 2", "3 4" };
    const expectedOutput = [_][]const []const u8{
        &[_][]const u8{"1-2-3-4"},
    };
    try quickMultiTestAll(src, inputs[0..], expectedOutput[0..]);
}

// ============================================================================
// End-to-end
// ============================================================================

test "end-to-end: positional with literal and fields" {
    const src = "[ one _ two ] 'strings baby' one two";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{ "strings baby", "aa", "cc" };
    try quickTest(src, input, expectedOutput[0..]);
}

test "end-to-end: positional with interpolation" {
    const src = "[one _ two ] one 'strings {two}'";
    const input = "aa bb cc";
    const expectedOutput = [_][]const u8{ "aa", "strings cc" };
    try quickTest(src, input, expectedOutput[0..]);
}

// ============================================================================
// Failures
// ============================================================================

test "fail: missing input" {
    const src = "[ one two three] one two three";
    const input = "aa bb";
    try failTest(src, input, DestructError.missing_input);
}

test "fail: ellipsis with empty input" {
    const src = "[ ... one ] one";
    const input = "";
    try failTest(src, input, DestructError.missing_input);
}

test "fail: non-alpha field name" {
    const src = "[ one two 3hree] one two three";
    try failCompile(src, DestructError.ref_non_alpha);
}

test "fail: underscore in output expression" {
    const src = "[ one _ two ] one _";
    const input = "aa bb cc";
    try failTest(src, input, DestructError.unexpected_char);
}

test "fail: missing paren in stream" {
    const src = "[ one _ two ].filter(eq(one.upper() 'AA') one";
    try failCompile(src, DestructError.unexpected_char);
}

test "fail: unterminated positional input" {
    const src = "[a b";
    try failCompile(src, DestructError.unexpected_char);
}

test "fail: unterminated template input" {
    const src = "'foo{a}";
    try failCompile(src, DestructError.unexpected_char);
}

test "fail: reduce scope is not a function call" {
    const src = "[a].reduce([b=a]) b";
    try failCompile(src, DestructError.unexpected_char);
}
