import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";

const cli = "./zig-out/bin/react-markup";
const run = (input, args = []) =>
  spawnSync(cli, args, { input, encoding: "utf8", timeout: 10000 });
const request = (root) => JSON.stringify({ mode: "static", root });
const text = (value) => ({ text: value });
const element = (tag, children = [], attrs = []) => ({ element: { tag, children, attrs } });
const first = request(text("ok &"));
const title = { name: "title", value: "one" };
const wrap = (count) => {
  let node = text("x");
  while (count-- > 0) node = element("b", [node]);
  return node;
};
const bad = [
  ["", "UnexpectedEndOfInput"],
  ["{", "UnexpectedEndOfInput"],
  ["!", "SyntaxError"],
  ['{"mode":"0","root":{"text":"hi"}}', "UnsupportedName"],
  ['{"mode":0,"root":{"text":"hi"}}', "ExpectedString"],
  ['{"mode":"static","root":{"text":"a","text":"b"}}', "DuplicateField"],
  [request({}), "ExpectedOneNode"],
  [request({ ...text("a"), ...element("p") }), "ExpectedOneNode"],
  [request({ text: [] }), "ExpectedString"],
  [request(text("\u0000")), "InvalidText"],
  [request(element("0")), "UnsupportedName"],
  [request(element("script")), "UnsupportedName"],
  [request(element("div", [], [{ name: "style", value: "display:block" }])), "UnsupportedName"],
  [request(element("hr", [text("")])), "VoidChildren"],
  [request(element("p", [], [title, title])), "DuplicateAttribute"],
  [request(element("p", "bad")), "ExpectedArray"],
  [request(element("p", [], "bad")), "ExpectedArray"],
  [request({ element: { tag: "p", style: {} } }), "UnknownField"],
  [request({ element: {} }), "MissingField"],
  [request({ element: [] }), "ExpectedObject"],
  [request(wrap(33)), "TooDeep"],
  ["[".repeat(110) + "]".repeat(110), "TooDeep"],
  [first.padEnd(65537), "StreamTooLong"],
];
for (const [invalid, reason] of bad) {
  const result = run(first + "\n" + invalid + "\n" + first + "\n");
  assert.equal(result.status, 2, result.stderr);
  assert.equal(result.stdout, '"ok &amp;"\n');
  assert.equal(result.stderr, "react-markup: line 2: " + reason + "\n");
}
const boundary = run(first.padEnd(65536) + "\n" + request(wrap(32)) + "\r\n" + first);
assert.equal(boundary.status, 0, boundary.stderr);
assert.equal(boundary.stdout, '"ok &amp;"\n"' + "<b>".repeat(32) + "x" + "</b>".repeat(32) + '"\n"ok &amp;"\n');
assert.equal(boundary.stderr, "");
const usage = run(first, ["extra"]);
assert.equal(usage.status, 2);
assert.equal(usage.stdout, "");
assert.equal(usage.stderr, "usage: react-markup < requests.jsonl\n");
assert.equal(run("").status, 0);
console.log("PASS", bad.length, "invalid records, prefix retention, size and depth limits, recovery");
