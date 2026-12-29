# React DOM server markup in Zig

Render an already resolved tree of ordinary HTML elements and text.
Choose `static` to concatenate adjacent text or `string` to preserve
the boundaries React 19 writes between adjacent strings. Neither the
library nor the command needs Node to run.

## See the difference

Start in a scratch directory on Linux x86-64 with Git, Bash and Zig
0.17.1 installed. Run the following commands.

```sh
git clone https://github.com/smithersai/react-dom-server-zig.git
cd react-dom-server-zig
zig build
zig build test --summary all
zig-out/bin/react-markup <<'JSON'
{"mode":"static","root":{"element":{"tag":"p","children":[{"text":"A & "},{"text":"B"}]}}}
{"mode":"string","root":{"element":{"tag":"p","children":[{"text":"A & "},{"text":"B"}]}}}
JSON
```

A clean run reports 13 passing tests. The command prints one JSON string per line.

```text
"<p>A &amp; B</p>"
"<p>A &amp; <!-- -->B</p>"
```

Both strings display the same text. The comment in the second records
where the first text child ends. The two formats are different byte
sequences. Select the matching mode when comparing a consumer.

Try an unsupported tag.

```sh
echo '{"mode":"static","root":{"element":{"tag":"0"}}}' | zig-out/bin/react-markup
```

Expect exit code 2, empty standard output and
`react-markup: line 1: UnsupportedName` on standard error. Replace
`"0"` with `"p"` and expect `"<p></p>"` on standard output.
With a batch, output from earlier valid lines remains on standard
output. The command stops at the first error.

## Verify an upgrade with a warm cache

After switching revisions, run `zig build` again and repeat the two
requests above. Compare their output byte for byte with the saved lines.
The test binary can stay unchanged across a CLI update. In that case
`zig build test --summary all` can show `run test cached` without a count.

To execute the suite again and see the count, run this from the library
directory. It uses a new local test cache and removes it on exit. Your
existing build cache and saved output stay in place.

```sh
sh tests/fresh.sh
```

Expect `13/13 tests passed`. A failing test still exits with a nonzero
status. To roll back, return to the previous revision, rebuild, and
compare the two saved results again.

## Write several markup fragments to one file

Run the commands in order when they share an output file. A grouped
redirect opens the file once. Each command starts at the position left
by the preceding command. Use `>>` to append from a later shell command.

After `zig build`, run `sh tests/redirection.sh` from the repository root.
It compares a group of two commands and an append with the same three
results saved independently. Success is silent. The check uses a temporary
directory and removes it on exit. Repeat it after upgrading before using
grouped output. To roll back, restore the old revision and build again.
With the older executable, save each result separately and concatenate
the files in order.

## Import the module

Create an empty directory next to `react-dom-server-zig`. Run
`zig init` in the empty directory. Add this entry inside
`.dependencies` in `build.zig.zon`.

```zig
.react_dom_server = .{ .path = "../react-dom-server-zig" },
```

In `build.zig`, after the declaration of `exe`, add these lines.

```zig
const dep = b.dependency("react_dom_server", .{ .target = target, .optimize = optimize });
exe.root_module.addImport("react_dom_server", dep.module("react_dom_server"));
```

Replace `src/main.zig` with this program.

```zig
const std = @import("std");
const dom = @import("react_dom_server");

pub fn main() !void {
    const allocator = std.heap.page_allocator;
    const root: dom.Node = .{ .element = .{
        .tag = .code,
        .attrs = &.{.{ .name = .className, .value = "sample" }},
        .children = &.{ .{ .text = "a" }, .{ .text = "<b" } },
    } };
    const html = try dom.render(allocator, root, .static, .{});
    defer allocator.free(html);
    std.debug.print("{s}\n", .{html});
}
```

Run `zig build run` and expect `<code class="sample">a&lt;b</code>`
on standard error. Change `.static` to `.string`, run again and expect
`<code class="sample">a<!-- -->&lt;b</code>`. Restore `.static` and
rerun to check the original output. The renderer borrows the tree
during the call. The returned slice belongs to the caller.

## Input contract

A JSON line has a `mode` and a `root`. The root and each child have
either a `text` string or an `element` object. Each element specifies
a `tag`. Its optional `attrs` and `children` arrays default to empty.
Each attribute has a `name` and a string `value`. Keep the original
order. For example, a code block can use this record.

```json
{"mode":"static","root":{"element":{"tag":"pre","attrs":[{"name":"className","value":"block"}],"children":[{"element":{"tag":"code","children":[{"text":"x < 2"}]}}]}}}
```

- [Tag and Prop](src/root.zig) list all allowed names. They include
  `className`, `tabIndex` and `htmlFor`, which become `class`,
  `tabindex` and `for`. Duplicate props fail. The void elements
  `hr` and `br` never take children.
- Pass valid UTF-8 without NUL. The output escapes both text and
  attribute values. Empty strings do not break text adjacency.
  A single direct string child of `pre` starting with LF gets a second
  LF so an HTML parser can consume one. Multiple children keep the
  original leading LF.
- The CLI accepts 65,536 bytes per input record before LF and at most
  104 nested JSON containers. The library allows 32 nested elements,
  16,384 node visits and 4 MiB of rendered HTML per request. A caller
  can lower those limits. The CLI releases its buffers between records.

Use this package to compare specific markup. Keep React for component
execution, state, hydration, events, interactive behavior, Suspense,
raw HTML, styles, links, SVG, forms and document metadata. A byte
comparison cannot establish browser layout or accessibility.

## Check the reference versions

In the library directory, use Node 24.22.2 or 26.15.1 with npm.
Only the fetch needs network access. It installs three isolated,
lockfile-pinned pairs of React and React DOM without lifecycle scripts.

```sh
zig build
zig build test -Doptimize=ReleaseSafe --summary all
bash tests/fetch.sh
bash tests/compare.sh
```

Expect 13 passing native tests. React 19.3.1, 19.3.0 and 19.2.7 each
pass 1,389 static and 1,389 string comparisons. The CLI tests check
23 invalid records, retention of prior results, size and depth
boundaries and recovery. Run the comparison again after changing
either side. Pin the tested revision and retain the original renderer
until the application passes its own checks. Restore that renderer
to roll back. To remove the walkthrough, delete the two scratch
directories you created.

Released under the [MIT license](LICENSE).
