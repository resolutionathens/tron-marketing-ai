#!/usr/bin/env bash
# Fixture test for md-to-adf.mjs (MD-1986).
#
# Locks in the MD-1944 fix: inline `code` marks must be stripped (acli's
# --description-file rejects them) while fenced code blocks (codeBlock nodes)
# and other marks (strong/em) survive untouched.
#
#   bash tools/md-to-adf/test-md-to-adf.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
CLI="$HERE/md-to-adf.mjs"

node -e 0 >/dev/null 2>&1 || { echo "SKIP: no runnable node"; exit 77; }
[ -d "$HERE/node_modules/markdown-to-adf" ] || { echo "SKIP: markdown-to-adf not installed (run once to lazy-install)"; exit 77; }

fail=0
ok()  { echo "  ok  : $1"; }
bad() { echo "  FAIL: $1"; fail=1; }

# --- 1) inline `code` marks are stripped, text is kept ------------------------
out="$(printf 'Run `npm install` in the repo.\n' | node "$CLI")"; rc=$?
[ "$rc" -eq 0 ] && ok "inline code: exits 0" || bad "inline code: exit $rc"
printf '%s' "$out" | grep -q '"type":"code"' && bad "inline code: a code mark survived (got: $out)" || ok "inline code: no code mark in output"
printf '%s' "$out" | grep -q 'npm install' && ok "inline code: text content preserved" || bad "inline code: text content lost (got: $out)"

# --- 2) fenced code blocks are preserved as codeBlock nodes -------------------
out="$(printf '```js\nconst x = 1;\n```\n' | node "$CLI")"; rc=$?
[ "$rc" -eq 0 ] && ok "codeBlock: exits 0" || bad "codeBlock: exit $rc"
printf '%s' "$out" | grep -q '"type":"codeBlock"' && ok "codeBlock: codeBlock node preserved" || bad "codeBlock: codeBlock node missing (got: $out)"
printf '%s' "$out" | grep -q 'const x = 1;' && ok "codeBlock: code content preserved" || bad "codeBlock: code content lost (got: $out)"

# --- 3) other marks (strong/em) survive untouched -----------------------------
out="$(printf '**bold** and *italic* text.\n' | node "$CLI")"; rc=$?
[ "$rc" -eq 0 ] && ok "other marks: exits 0" || bad "other marks: exit $rc"
printf '%s' "$out" | grep -q '"type":"strong"' && ok "other marks: strong mark preserved" || bad "other marks: strong mark missing (got: $out)"
printf '%s' "$out" | grep -q '"type":"em"' && ok "other marks: em mark preserved" || bad "other marks: em mark missing (got: $out)"

# --- 4) blockquotes are flattened to italicized paragraphs, no blockQuote node -
out="$(printf '> quoted text\n' | node "$CLI")"; rc=$?
[ "$rc" -eq 0 ] && ok "blockquote: exits 0" || bad "blockquote: exit $rc"
printf '%s' "$out" | grep -q '"type":"blockQuote"' && bad "blockquote: a blockQuote node survived (got: $out)" || ok "blockquote: no blockQuote node in output"
printf '%s' "$out" | grep -q '"type":"em"' && ok "blockquote: text is italicized" || bad "blockquote: em mark missing (got: $out)"
printf '%s' "$out" | grep -q 'quoted text' && ok "blockquote: text content preserved" || bad "blockquote: text content lost (got: $out)"

# --- 5) blockquoted fenced code blocks: no em mark leaks into codeBlock text --
out="$(printf '> ```js\n> const x = 1;\n> ```\n' | node "$CLI")"; rc=$?
[ "$rc" -eq 0 ] && ok "blockquoted codeBlock: exits 0" || bad "blockquoted codeBlock: exit $rc"
printf '%s' "$out" | grep -q '"type":"blockQuote"' && bad "blockquoted codeBlock: a blockQuote node survived (got: $out)" || ok "blockquoted codeBlock: no blockQuote node in output"
printf '%s' "$out" | grep -q '"type":"em"' && bad "blockquoted codeBlock: em mark leaked into codeBlock (got: $out)" || ok "blockquoted codeBlock: no em mark on codeBlock text"
printf '%s' "$out" | grep -q 'const x = 1;' && ok "blockquoted codeBlock: code content preserved" || bad "blockquoted codeBlock: code content lost (got: $out)"

# --- 6) output is valid ADF JSON (doc node, version 1) ------------------------
out="$(printf 'Plain text with `inline code` and a heading.\n\n# Heading\n' | node "$CLI")"; rc=$?
printf '%s' "$out" | node -e '
  let data = "";
  process.stdin.on("data", (c) => (data += c));
  process.stdin.on("end", () => {
    const doc = JSON.parse(data);
    if (doc.type !== "doc") throw new Error("root type is not doc: " + doc.type);
    if (doc.version !== 1) throw new Error("unexpected version: " + doc.version);
  });
' <<<"$out" && ok "valid ADF: root is a doc, version 1" || bad "valid ADF: malformed output (got: $out)"

# --- 7) file argument form: passes file directly without hanging ----------------
tmpfile="$(mktemp)"
printf '**bold** file content\n' > "$tmpfile"
out="$(node "$CLI" "$tmpfile")"; rc=$?
rm -f "$tmpfile"
[ "$rc" -eq 0 ] && ok "file argument: exits 0" || bad "file argument: exit $rc"
printf '%s' "$out" | grep -q '"type":"strong"' && ok "file argument: marks preserved" || bad "file argument: marks missing (got: $out)"
printf '%s' "$out" | grep -q 'bold' && ok "file argument: content preserved" || bad "file argument: content lost (got: $out)"

# --- 8) file argument matches stdin form output (same content) -------------------
tmpfile="$(mktemp)"
testcontent=$'Run `npm install` now.\n\n## Setup\n\nFollow the steps.\n'
printf '%s' "$testcontent" > "$tmpfile"
piped="$(printf '%s' "$testcontent" | node "$CLI")"
fromfile="$(node "$CLI" "$tmpfile")"
rm -f "$tmpfile"
[ "$piped" = "$fromfile" ] && ok "file vs stdin: identical output" || bad "file vs stdin: output differs (piped: $piped) (file: $fromfile)"

# --- 9) the PR / Test Branch / Branch line becomes three colored panels (MD-3431) -
# PR in a note panel (purple), Test Branch in info (blue), Branch in success (green),
# each label bold and each value kept with its marks, as QA formats them (SR-4339).
panels() { node "$CLI" | node -e '
  let data = "";
  process.stdin.on("data", (c) => (data += c));
  process.stdin.on("end", () => {
    const doc = JSON.parse(data);
    console.log(doc.content.map((n) => n.type === "panel"
      ? n.attrs.panelType + "=" + n.content[0].content.map((t) => (t.marks || []).map((m) => m.type).join("+") + ":" + t.text).join("|")
      : n.type).join(" "));
  });'; }
out="$(printf 'PR: [add PR]   Test Branch: [add link]   Branch: [add name]\n\n## 1. Problem\n' | panels)"
[ "$out" = "note=strong:PR:|: |:[add PR] info=strong:Test Branch:|: |:[add link] success=strong:Branch:|: |:[add name] heading" ] \
  && ok "top fields: three panels, in order, bold labels" || bad "top fields: wrong panels (got: $out)"
out="$(printf 'PR: https://github.com/x/y/pull/7 Test Branch: https://facilitron-pr-7.facilitron.com Branch: SR-7-fix\n' | panels)"
[ "$out" = "note=strong:PR:|: |link:https://github.com/x/y/pull/7 info=strong:Test Branch:|: |link:https://facilitron-pr-7.facilitron.com success=strong:Branch:|: |:SR-7-fix" ] \
  && ok "top fields: links in the values stay links" || bad "top fields: values lost their links (got: $out)"
out="$(printf '**PR:** done\n**Test Branch:** none\n**Branch:** b\n' | panels)"
[ "$out" = "note=strong:PR:|: |:done info=strong:Test Branch:|: |:none success=strong:Branch:|: |:b" ] \
  && ok "top fields: bold labels on three lines" || bad "top fields: three-line form (got: $out)"
out="$(printf 'PR: a   Test Branch: b   Branch: c\nThe body starts here.\n' | panels)"
[ "$out" = "note=strong:PR:|: |:a info=strong:Test Branch:|: |:b success=strong:Branch:|: |:c paragraph" ] \
  && ok "top fields: a line straight under them stays out of the Branch panel" || bad "top fields: prose joined the Branch panel (got: $out)"
out="$(printf '**PR:** a\n**Test Branch:** b\n**Branch:** c\nThe body starts here.\n' | panels)"
[ "$out" = "note=strong:PR:|: |:a info=strong:Test Branch:|: |:b success=strong:Branch:|: |:c paragraph" ] \
  && ok "top fields: the three-line form keeps the next line out too" || bad "top fields: three-line form took the next line (got: $out)"
out="$(printf '**PR:** a **Test Branch:** b **Branch:** c\nThe body starts here.\n' | panels)"
[ "$out" = "note=strong:PR:|: |:a info=strong:Test Branch:|: |:b success=strong:Branch:|: |:c paragraph" ] \
  && ok "top fields: bold labels on one line keep the next line out too" || bad "top fields: bold one-line form took the next line (got: $out)"
out="$(printf '~~~\n```\nPR: a Test Branch: b Branch: c\nnext\n~~~\n' | node "$CLI" | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>console.log(JSON.stringify(JSON.parse(d).content[0].content[0].text)))')"
[ "$out" = '"```\nPR: a Test Branch: b Branch: c\nnext"' ] \
  && ok "top fields: a fenced code sample stays as written" || bad "top fields: changed a fenced code sample (got: $out)"
out="$(printf 'PR: [Fix Test Branch: label](https://x/pr/1) Test Branch: b Branch: c\n' | panels)"
[ "$out" = "note=strong:PR:|: |link:Fix Test Branch: label info=strong:Test Branch:|: |:b success=strong:Branch:|: |:c" ] \
  && ok "top fields: a label inside link text is no field" || bad "top fields: split inside link text (got: $out)"
out="$(printf 'PR review: Test Branch: is not it\n\nSee PR: 7, Test Branch: x, Branch: y\n\n```\nPR: a Test Branch: b Branch: c\n```\n' | panels)"
[ "$out" = "paragraph paragraph codeBlock" ] && ok "top fields: other lines and code blocks stay as they are" || bad "top fields: converted a line it should not (got: $out)"

echo
[ "$fail" -eq 0 ] && echo "ALL PASS" || { echo "FAILURES above"; exit 1; }
