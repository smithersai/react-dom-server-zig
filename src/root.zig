//! Render a restricted HTML tree with React 19's static or string text semantics.
//! The caller supplies the resolved element tree, in attribute and child order.
const std = @import("std");
const Text = []const u8;
const Allocator = std.mem.Allocator;

pub const Mode = enum { static, string };
pub const Tag = enum {
    div,
    span,
    section,
    article,
    p,
    b,
    i,
    strong,
    em,
    h1,
    h2,
    h3,
    h4,
    h5,
    h6,
    main,
    header,
    footer,
    pre,
    code,
    kbd,
    samp,
    small,
    mark,
    ul,
    ol,
    li,
    button,
    label,
    br,
    hr,
};

/// Only ordinary string props are supported. No raw markup, URLs or event handlers.
pub const Prop = enum {
    id,
    className,
    title,
    role,
    @"aria-label",
    @"aria-hidden",
    @"aria-live",
    @"data-testid",
    @"data-state",
    lang,
    dir,
    tabIndex,
    htmlFor,

    pub fn htmlName(self: Prop) Text {
        return switch (self) {
            .className => "class",
            .tabIndex => "tabindex",
            .htmlFor => "for",
            else => @tagName(self),
        };
    }
};

pub const Attribute = struct {
    name: Prop,
    value: Text,
};

pub const Element = struct {
    tag: Tag,
    attrs: []const Attribute = &.{},
    children: []const Node = &.{},
};

pub const Node = union(enum) {
    text: Text,
    element: Element,
};

pub const Limits = struct {
    /// Maximum number of nested elements. Text nodes do not add depth.
    depth: usize = 32,
    /// Counts every visit, including empty strings and repeated child references.
    nodes: usize = 16_384,
    /// Maximum bytes after escaping and insertion of tags and text markers.
    bytes: usize = 4 * 1024 * 1024,
};

pub const Error = Allocator.Error || error{
    InvalidText,
    DuplicateAttribute,
    VoidChildren,
    TooDeep,
    TooManyNodes,
    TooLarge,
    InvalidLimits,
};

/// Render into a new owned slice. Release with allocator.free(). No partial
/// result escapes on failure. Limits may lower the defaults, never raise them.
pub fn render(allocator: Allocator, root: Node, mode: Mode, limits: Limits) Error![]u8 {
    const ceiling: Limits = .{};
    if (limits.depth > ceiling.depth or limits.nodes > ceiling.nodes or limits.bytes > ceiling.bytes)
        return error.InvalidLimits;
    var out: Renderer = .{ .allocator = allocator, .mode = mode, .remaining = limits };
    defer out.bytes.deinit(allocator);
    try out.visit(root, 0, false);
    return out.bytes.toOwnedSlice(allocator);
}

const Renderer = struct {
    allocator: Allocator,
    mode: Mode,
    remaining: Limits,
    bytes: std.ArrayList(u8) = .empty,

    fn raw(self: *Renderer, text: Text) Error!void {
        if (text.len > self.remaining.bytes) return error.TooLarge;
        self.remaining.bytes -= text.len;
        try self.bytes.appendSlice(self.allocator, text);
    }

    fn escaped(self: *Renderer, text: Text) Error!void {
        if (text.len > self.remaining.bytes) return error.TooLarge;
        if (!std.unicode.utf8ValidateSlice(text) or std.mem.findScalar(u8, text, 0) != null)
            return error.InvalidText;
        var start: usize = 0;
        for (text, 0..) |ch, i| {
            const entity: Text = switch (ch) {
                '&' => "&amp;",
                '<' => "&lt;",
                '>' => "&gt;",
                '"' => "&quot;",
                '\'' => "&#x27;",
                else => continue,
            };
            try self.raw(text[start..i]);
            try self.raw(entity);
            start = i + 1;
        }
        try self.raw(text[start..]);
    }

    fn visit(self: *Renderer, node: Node, depth: usize, adjacent: bool) Error!void {
        if (self.remaining.nodes == 0) return error.TooManyNodes;
        self.remaining.nodes -= 1;
        switch (node) {
            .text => |value| {
                if (value.len == 0) return;
                if (adjacent and self.mode == .string) try self.raw("<!-- -->");
                try self.escaped(value);
            },
            .element => |element| {
                if (depth >= self.remaining.depth) return error.TooDeep;
                try self.tag(element, depth + 1);
            },
        }
    }

    fn tag(self: *Renderer, element: Element, depth: usize) Error!void {
        const name = @tagName(element.tag);
        try self.raw("<");
        try self.raw(name);
        var seen: u16 = 0;
        for (element.attrs) |attr| {
            const mask = @as(u16, 1) << @backingInt(attr.name);
            if (seen & mask != 0) return error.DuplicateAttribute;
            seen |= mask;
            try self.raw(" ");
            try self.raw(attr.name.htmlName());
            try self.raw("=\"");
            try self.escaped(attr.value);
            try self.raw("\"");
        }
        const children = element.children;
        if (element.tag == .br or element.tag == .hr) {
            if (children.len != 0) return error.VoidChildren;
            return self.raw("/>");
        }
        try self.raw(">");
        // A lone string is a direct children prop. React preserves its leading
        // LF in a pre by compensating for the one consumed by the HTML parser.
        if (element.tag == .pre and children.len == 1 and children[0] == .text and
            std.mem.startsWith(u8, children[0].text, "\n")) try self.raw("\n");
        var adjacent = false;
        for (children) |child| {
            try self.visit(child, depth, adjacent);
            switch (child) {
                .element => adjacent = false,
                .text => |value| if (value.len != 0) {
                    adjacent = true;
                },
            }
        }
        try self.raw("</");
        try self.raw(name);
        try self.raw(">");
    }
};

test {
    _ = @import("tests.zig");
}
