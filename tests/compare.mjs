import assert from "node:assert/strict";
import { isUtf8 } from "node:buffer";
import { spawnSync } from "node:child_process";
import { createRequire } from "node:module";

process.env.NODE_ENV = "production";

function reference(version) {
  const load = createRequire(new URL(`./node_modules/reference-${version}/package.json`, import.meta.url));
  const React = load("react");
  const server = load("react-dom/server");
  assert.equal(React.version, version);
  assert.equal(load("react-dom/package.json").version, version);
  assert.equal(server.version, version);
  assert.equal(createRequire(load.resolve("react-dom/server"))("react"), React,
    `react-dom/server ${version} resolved a different React instance`);

  function build(node) {
    if ("text" in node) return node.text;
    const { tag, attrs = [], children = [] } = node.element;
    const props = Object.fromEntries(attrs.map(({ name, value }) => [name, value]));
    return React.createElement(tag, props, ...children.map(build));
  }

  return {
    version,
    render({ mode, root }) {
      const render = mode === "static" ? server.renderToStaticMarkup : server.renderToString;
      return render(build(root));
    },
  };
}

const tags = [
  "div", "span", "section", "article", "p", "b", "i", "strong", "em",
  "h1", "h2", "h3", "h4", "h5", "h6", "main", "header", "footer", "pre",
  "code", "kbd", "samp", "small", "mark", "ul", "ol", "li", "button", "label", "br", "hr",
];
const names = [
  "id", "className", "title", "role", "aria-label", "aria-hidden", "aria-live",
  "data-testid", "data-state", "lang", "dir", "tabIndex", "htmlFor",
];
const values = [
  "", " ", "  a  b  ", "\n", "\n\nhello", "\r\nhello", "\r", "\t", "\f", "\b", "\u0001",
  "0", "-1", "03", "false", "true", "auto", "'\"&<>", "&amp; &#x27;", "<!-- -->",
  "</div><br/>", "a\\b/c", "مرحبا بالعالم", "👩🏾‍💻🚉", "漢字", "e\u0301", "é", "\u00a0",
  "\u2028\u2029", "\uFEFF", "\u2067عربي\u2069", "🗺️\n& <東京>",
];

function element(tag, props = {}, ...children) {
  const attrs = Object.entries(props).map(([name, value]) => ({ name, value }));
  return { element: {
    tag, attrs, children: children.map(child => typeof child === "string" ? { text: child } : child),
  } };
}

function* roots() {
  for (const value of values) {
    yield { text: value };
    yield element("pre", {}, value);
    yield element("pre", {}, value, "");
    if (value !== "") yield element("pre", {}, "", value);
    yield element("pre", {}, element("code", {}, value));
  }

  for (const [i, tag] of tags.entries()) {
    yield { element: { tag } };
    const children = tag === "br" || tag === "hr" ? [] : ["one", "", "two"];
    for (const [j, name] of names.entries()) {
      const value = values[(i + j) % values.length];
      yield element(tag, { [name]: value }, ...children);
    }
    const attrs = names.map((name, j) => [name, values[(i + j) % values.length]]);
    yield element(tag, Object.fromEntries(attrs), ...children);
    yield element(tag, Object.fromEntries(attrs.reverse()), ...children);
  }

  // Empty children affect the shape of props.children. Exercise every boundary
  // around them, including separators that cross empty strings or nested tags.
  const parts = ["", " ", "\nx", "ع", "&", element("br"), element("span", {}, "a", "b")];
  for (const tag of ["pre", "div"]) {
    for (const a of parts) for (const b of parts) for (const c of parts) {
      yield element(tag, {}, a, b, c);
    }
  }

  let nested = { text: "🧭" };
  for (let depth = 1; depth <= 31; depth++) {
    nested = element("span", { id: String(depth) }, "(", "", nested, ")", " ");
    yield nested;
  }

  for (const n of [1, 2, 5, 12, 32, 64]) {
    const items = Array.from({ length: n }, (_, i) =>
      element("li", { "data-testid": `item-${i}` },
        element("strong", {}, "Item ", String(i)), " — ", values[i % values.length],
        element("button", { "aria-label": `Save "${i}"`, tabIndex: "0" }, "Save")));
    yield element("section", { className: "results" },
      element("header", {}, element("h2", {}, "Results (", String(n), ")")),
      element("ol", {}, ...items), element("footer", {}, "End of results"));
  }

  for (const length of [63, 64, 255, 256, 1023, 1024, 4095, 4096, 8191, 8192, 32000]) {
    yield element("code", {}, "x".repeat(length), "🚀", "'\"&<>");
  }
}

const references = ["19.3.1", "19.3.0", "19.2.7"].map(reference);
const cases = [];
for (const root of roots()) {
  for (const mode of ["static", "string"]) cases.push({ mode, root });
}
const inputs = cases.map(test => JSON.stringify(test));
assert.equal(new Set(inputs).size, inputs.length, "duplicate input");
assert(inputs.every(line => Buffer.byteLength(line) < 32 * 1024));
const result = spawnSync("./zig-out/bin/react-markup", {
  input: inputs.join("\n") + "\n",
  maxBuffer: 8 * 1024 * 1024,
  timeout: 60_000,
});
if (result.error) throw result.error;
assert.equal(result.status, 0, `CLI failed (${result.status ?? result.signal}) ${result.stderr}`);
assert.equal(result.stderr.length, 0, result.stderr.toString());
assert(isUtf8(result.stdout), "CLI produced invalid UTF-8");
const lines = result.stdout.toString().split("\n");
assert.equal(lines.pop(), "", "missing final newline");
assert.equal(lines.length, cases.length, "expected one line per input");

for (const [i, test] of cases.entries()) {
  let html;
  try {
    html = JSON.parse(lines[i]);
  } catch (cause) {
    throw new Error(`Invalid JSON output on line ${i + 1} for ${inputs[i]}`, { cause });
  }
  for (const ref of references) {
    assert.equal(html, ref.render(test), `React ${ref.version}, line ${i + 1}, ${inputs[i]}`);
  }
}
for (const { version } of references) {
  console.log(`React ${version} passed ${cases.length / 2} static and ${cases.length / 2} string cases`);
}
