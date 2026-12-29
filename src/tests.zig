const std = @import("std");
const t = std.testing;
const dom = @import("root.zig");

fn text(value: []const u8) dom.Node {
    return .{ .text = value };
}

fn tag(name: dom.Tag, children: []const dom.Node) dom.Node {
    return .{ .element = .{ .tag = name, .children = children } };
}

fn expect(node: dom.Node, mode: dom.Mode, expected: []const u8) !void {
    const result = try dom.render(t.allocator, node, mode, .{});
    defer t.allocator.free(result);
    try t.expectEqualStrings(expected, result);
}

test "escape text and attribute values while retaining order and case" {
    const node: dom.Node = .{ .element = .{
        .tag = .label,
        .attrs = &.{
            .{ .name = .htmlFor, .value = "x&y" },
            .{ .name = .className, .value = "<a>" },
            .{ .name = .title, .value = "a'\"b" },
            .{ .name = .tabIndex, .value = "0" },
            .{ .name = .@"aria-label", .value = "" },
        },
        .children = &.{text("A'<&>\"💫")},
    } };
    try expect(node, .static, "<label for=\"x&amp;y\" class=\"&lt;a&gt;\" title=\"a&#x27;&quot;b\" tabindex=\"0\" aria-label=\"\">A&#x27;&lt;&amp;&gt;&quot;💫</label>");
}

test "insert markers only between adjacent nonempty strings in string mode" {
    const node = tag(.div, &.{ text("a"), text(""), text("b"), tag(.em, &.{}), text("c"), text("d") });
    try expect(node, .string, "<div>a<!-- -->b<em></em>c<!-- -->d</div>");
    try expect(node, .static, "<div>ab<em></em>cd</div>");
}

test "text adjacency belongs to the immediate parent" {
    try expect(tag(.p, &.{ text("A"), tag(.b, &.{ text("B"), text("C") }), text("D") }), .string, "<p>A<b>B<!-- -->C</b>D</p>");
}

test "pre duplicates an initial LF on a single direct string only" {
    try expect(tag(.pre, &.{text("\na")}), .static, "<pre>\n\na</pre>");
    try expect(tag(.pre, &.{ text(""), text("\na") }), .string, "<pre>\na</pre>");
    try expect(tag(.pre, &.{ text("\na"), text("b") }), .string, "<pre>\na<!-- -->b</pre>");
    try expect(tag(.pre, &.{tag(.code, &.{text("\na")})}), .static, "<pre><code>\na</code></pre>");
}

test "void tags cannot silently discard children" {
    try expect(tag(.div, &.{ tag(.br, &.{}), tag(.hr, &.{}) }), .static, "<div><br/><hr/></div>");
    try t.expectError(error.VoidChildren, dom.render(t.allocator, tag(.br, &.{text("")}), .string, .{}));
}

test "attribute uniqueness even with an empty value" {
    const node: dom.Node = .{ .element = .{ .tag = .button, .attrs = &.{
        .{ .name = .id, .value = "" }, .{ .name = .id, .value = "abc" },
    } } };
    try t.expectError(error.DuplicateAttribute, dom.render(t.allocator, node, .string, .{}));
}

test "reject malformed UTF-8 and NUL before emitting a result" {
    for ([_][]const u8{ "a\x00", "\xff", "\xed\xa0\x80" }) |bad| {
        try t.expectError(error.InvalidText, dom.render(t.allocator, text(bad), .string, .{}));
        const node: dom.Node = .{ .element = .{ .tag = .p, .attrs = &.{.{ .name = .title, .value = bad }} } };
        try t.expectError(error.InvalidText, dom.render(t.allocator, node, .static, .{}));
    }
}

test "size budget counts expanded text and tag delimiters" {
    const input = tag(.b, &.{text("&")});
    const result = try dom.render(t.allocator, input, .static, .{ .bytes = 12 });
    defer t.allocator.free(result);
    try t.expectEqualStrings("<b>&amp;</b>", result);
    try t.expectError(error.TooLarge, dom.render(t.allocator, input, .static, .{ .bytes = 11 }));
    try t.expectError(error.TooLarge, dom.render(t.allocator, text("abc"), .string, .{ .bytes = 2 }));
    try expect(text(""), .string, "");
}

test "element depth counts nested tags and bounds cyclic inputs" {
    const node = tag(.div, &.{text("x")});
    const result = try dom.render(t.allocator, node, .static, .{ .depth = 1 });
    defer t.allocator.free(result);
    var loop = tag(.span, &.{});
    loop.element.children = @as(*[1]dom.Node, &loop);
    try t.expectError(error.TooDeep, dom.render(t.allocator, loop, .string, .{}));
}

test "even empty strings consume the node budget" {
    const node = tag(.p, &.{ text(""), text("") });
    try t.expectError(error.TooManyNodes, dom.render(t.allocator, node, .static, .{ .nodes = 2 }));
    const result = try dom.render(t.allocator, node, .static, .{ .nodes = 3 });
    defer t.allocator.free(result);
    try t.expectEqualStrings("<p></p>", result);
}

test "callers cannot raise safety limits" {
    const defaults: dom.Limits = .{};
    for ([_]dom.Limits{ .{ .depth = defaults.depth + 1 }, .{ .nodes = defaults.nodes + 1 }, .{ .bytes = defaults.bytes + 1 } }) |limits|
        try t.expectError(error.InvalidLimits, dom.render(t.allocator, text(""), .static, limits));
}

fn exercise(allocator: std.mem.Allocator) !void {
    const child = tag(.code, &.{text("<code>")});
    const node = tag(.div, &.{ child, child, text("&"), text("x") });
    const result = try dom.render(allocator, node, .string, .{});
    defer allocator.free(result);
    try t.expectEqualStrings("<div><code>&lt;code&gt;</code><code>&lt;code&gt;</code>&amp;<!-- -->x</div>", result);
}

test "release output buffers after each allocation failure" {
    try t.checkAllAllocationFailures(t.allocator, exercise, .{});
}
