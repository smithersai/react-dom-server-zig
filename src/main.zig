//! Process one independently bounded JSON request at a time.
const std = @import("std");
const dom = @import("react_dom_server");

const Value = std.json.Value;
const Allocator = std.mem.Allocator;
const Text = []const u8;
const max_line = 64 * 1024;

fn fields(value: Value, allowed: []const Text) !void {
    if (value != .object) return error.ExpectedObject;
    for (value.object.keys()) |key| {
        for (allowed) |name| {
            if (std.mem.eql(u8, key, name)) break;
        } else return error.UnknownField;
    }
}

fn required(value: Value, key: Text) !Value {
    return value.object.get(key) orelse error.MissingField;
}

fn string(value: Value) !Text {
    return if (value == .string) value.string else error.ExpectedString;
}

// The generic enum decoder also accepts decimal strings as tag indices.
// Only the documented prop and element names make sense on this wire.
fn tokenName(comptime T: type, value: Value) !T {
    return std.meta.stringToEnum(T, try string(value)) orelse error.UnsupportedName;
}

fn node(a: Allocator, value: Value, depth: usize) !dom.Node {
    try fields(value, &.{ "text", "element" });
    if (value.object.count() != 1) return error.ExpectedOneNode;
    if (value.object.get("text")) |v| return .{ .text = try string(v) };
    if (depth >= (dom.Limits{}).depth) return error.TooDeep;
    const el = try required(value, "element");
    try fields(el, &.{ "tag", "attrs", "children" });
    var element: dom.Element = .{ .tag = try tokenName(dom.Tag, try required(el, "tag")) };
    if (el.object.get("attrs")) |values| {
        if (values != .array) return error.ExpectedArray;
        const attrs = try a.alloc(dom.Attribute, values.array.items.len);
        for (values.array.items, attrs) |attr, *out| {
            try fields(attr, &.{ "name", "value" });
            out.* = .{
                .name = try tokenName(dom.Prop, try required(attr, "name")),
                .value = try string(try required(attr, "value")),
            };
        }
        element.attrs = attrs;
    }
    if (el.object.get("children")) |values| {
        if (values != .array) return error.ExpectedArray;
        const children = try a.alloc(dom.Node, values.array.items.len);
        for (values.array.items, children) |child, *out| out.* = try node(a, child, depth + 1);
        element.children = children;
    }
    return .{ .element = element };
}

fn markup(a: std.mem.Allocator, bytes: []const u8) ![]u8 {
    // Bound nesting before decoding recursive values. Inputs are objects,
    // arrays and strings only. A numeric enum must never select a tag.
    var scanner = std.json.Scanner.initCompleteInput(a, bytes);
    defer scanner.deinit();
    while (true) {
        const token = try scanner.next();
        switch (token) {
            .end_of_document => break,
            .number, .null, .true, .false => return error.ExpectedString,
            else => {},
        }
        if (scanner.stackHeight() > 104) return error.TooDeep;
    }
    const request = try std.json.parseFromSliceLeaky(Value, a, bytes, .{ .duplicate_field_behavior = .@"error" });
    try fields(request, &.{ "mode", "root" });
    const mode = try tokenName(dom.Mode, try required(request, "mode"));
    return dom.render(a, try node(a, try required(request, "root"), 0), mode, .{});
}

fn fail(line: usize, err: anyerror) u8 {
    std.debug.print("react-markup: line {d}: {s}\n", .{ line, @errorName(err) });
    return 2;
}

pub fn main(init: std.process.Init) !u8 {
    if ((try init.minimal.args.toSlice(init.arena.allocator())).len != 1) {
        std.debug.print("usage: react-markup < requests.jsonl\n", .{});
        return 2;
    }
    var buf: [max_line + 1]u8 = undefined;
    var input = std.Io.File.stdin().readerStreaming(init.io, &buf);
    var dst: [8192]u8 = undefined;
    var output = std.Io.File.stdout().writerStreaming(init.io, &dst);
    var number: usize = 1;
    while (true) : (number += 1) {
        const line = (input.interface.takeDelimiter('\n') catch |err| return fail(number, err)) orelse break;
        if (line.len > max_line) return fail(number, error.StreamTooLong);
        var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
        defer arena.deinit();
        const html = markup(arena.allocator(), line) catch |err| return fail(number, err);
        try std.json.Stringify.value(html, .{}, &output.interface);
        try output.interface.writeByte('\n');
        try output.interface.flush();
    }
    return 0;
}
