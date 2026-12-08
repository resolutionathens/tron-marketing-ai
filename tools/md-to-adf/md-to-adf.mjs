#!/usr/bin/env node
// Convert Markdown to Atlassian Document Format JSON (stdout) for Jira.
//
// Usage:  md-to-adf.mjs [--preset story|task|comment] [FILE]
//         md-to-adf.mjs [--preset story|task|comment] < input.md > out.adf.json
//
// Reads from FILE (positional arg) if provided, otherwise reads from stdin.
// Wraps the `markdown-to-adf` npm package. Default preset is `story` (full
// heading support), matching what the tron:jira skill needs for rich ticket
// descriptions passed to `acli ... --description-file`.

import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';
import { execSync } from 'child_process';

// Lazy-install our one dependency on first run. The tool is vendored in the
// plugin but its node_modules is not committed (keeps the repo lean), so the
// first invocation installs markdown-to-adf next to this script. Needs npm +
// network once; later runs find node_modules and skip straight through.
const __dir = path.dirname(fileURLToPath(import.meta.url));
if (!fs.existsSync(path.join(__dir, 'node_modules', 'markdown-to-adf'))) {
  console.error('md-to-adf: installing dependencies (first run, one time)…');
  execSync('npm install --silent --no-audit --no-fund --bin-links=false', { cwd: __dir, stdio: ['ignore', 'ignore', 'inherit'] });
}
// Codex hook fingerprinting rejects symlinks anywhere in the plugin. Older
// installs created this unused npm shortcut; unlink it without touching its target.
const markdownItBin = path.join(__dir, 'node_modules', '.bin', 'markdown-it');
try {
  if (fs.lstatSync(markdownItBin).isSymbolicLink()) fs.unlinkSync(markdownItBin);
} catch (error) {
  if (error.code !== 'ENOENT') throw error;
}
const { markdownToAdf } = await import('markdown-to-adf');

const args = process.argv.slice(2);
let preset = 'story';
let filePath = null;
const pi = args.indexOf('--preset');
if (pi !== -1 && args[pi + 1]) preset = args[pi + 1];

// Extract positional file argument, skipping --preset and its value
for (let i = 0; i < args.length; i++) {
  const arg = args[i];
  if (arg.startsWith('--')) {
    if (arg === '--preset') i++; // skip the flag and its value
  } else {
    filePath = arg;
    break;
  }
}

let md;
if (filePath) {
  md = fs.readFileSync(filePath, 'utf8');
} else {
  md = fs.readFileSync(0, 'utf8'); // fd 0 = stdin
}
// The top fields line (or its three-line form) is its own paragraph: a line of prose
// straight under it would otherwise join it and land in the Branch panel below.
function separateTopFields(text) {
  const lines = text.split('\n');
  const label = (line, name) => new RegExp(`^\\s*(\\*\\*)?${name}:`).test(line);
  let fence = null; // the open fence's marker, e.g. "```" or "~~~~"
  for (let i = 0; i < lines.length; i++) {
    const marker = /^\s*(`{3,}|~{3,})/.exec(lines[i]);
    if (marker) {
      const m = marker[1];
      if (!fence) fence = m;
      else if (m[0] === fence[0] && m.length >= fence.length && lines[i].trim() === m) fence = null;
      continue;
    }
    if (fence || !label(lines[i], 'PR')) continue;
    let end = -1;
    if (/\s(\*\*)?Test Branch:.*\s(\*\*)?Branch:/.test(lines[i])) end = i;
    else if (label(lines[i + 1] || '', 'Test Branch') && label(lines[i + 2] || '', 'Branch')) end = i + 2;
    if (end >= 0 && end + 1 < lines.length && lines[end + 1].trim() !== '') lines.splice(end + 1, 0, '');
  }
  return lines.join('\n');
}
md = separateTopFields(md);
const adf = markdownToAdf(md, { preset });

// Flatten `blockQuote` nodes. They are valid ADF per the Atlassian spec, but the `acli`
// backend this output is fed to (`acli ... --description-file`) rejects any document
// containing one with `InvalidPayloadException: INVALID_INPUT` (MD-2052). We replace
// each blockQuote with its child paragraphs directly, italicized so the quoted text is
// still visually distinguished, then splice them in place of the blockQuote node.
function addEmMark(node) {
  if (Array.isArray(node)) {
    node.forEach(addEmMark);
    return;
  }
  if (node && typeof node === 'object') {
    // codeBlock text nodes don't accept marks in ADF — leave quoted code blocks untouched.
    if (node.type === 'codeBlock') return;
    if (node.type === 'text') {
      node.marks = Array.isArray(node.marks) ? node.marks : [];
      if (!node.marks.some((m) => m && m.type === 'em')) node.marks.push({ type: 'em' });
    }
    for (const value of Object.values(node)) addEmMark(value);
  }
}
function flattenBlockquotes(node) {
  if (Array.isArray(node)) {
    node.forEach(flattenBlockquotes);
    for (let i = node.length - 1; i >= 0; i--) {
      const el = node[i];
      if (el && typeof el === 'object' && el.type === 'blockQuote') {
        const inner = Array.isArray(el.content) ? el.content : [];
        addEmMark(inner);
        node.splice(i, 1, ...inner);
      }
    }
    return;
  }
  if (node && typeof node === 'object') {
    for (const value of Object.values(node)) flattenBlockquotes(value);
  }
}
flattenBlockquotes(adf);

// Strip inline `code` marks. They are valid ADF per the Atlassian spec, but the `acli`
// backend this output is fed to (`acli ... --description-file`) rejects them with
// `InvalidPayloadException: INVALID_INPUT` — so any description with backticks (file
// paths, identifiers, flags) would fail to submit. We drop just the `code` mark; the
// text stays (readable as plain text). Fenced code blocks (`codeBlock` nodes) and
// `strong`/`em` marks are accepted by acli and are left intact. (MD-1944)
function stripCodeMarks(node) {
  if (Array.isArray(node)) {
    node.forEach(stripCodeMarks);
    return;
  }
  if (node && typeof node === 'object') {
    if (Array.isArray(node.marks)) {
      node.marks = node.marks.filter((m) => m && m.type !== 'code');
      if (node.marks.length === 0) delete node.marks;
    }
    for (const value of Object.values(node)) stripCodeMarks(value);
  }
}
stripCodeMarks(adf);

// The PR, Test Branch and Branch line at the top of a ticket
// ("PR: [add PR]   Test Branch: [add link]   Branch: [add name]") becomes three Jira
// panels, the way QA formats them by hand (SR-4339, MD-3431): PR in a note panel
// (purple), Test Branch in an info panel (blue), Branch in a success panel (green),
// each with its label in bold. A top-level paragraph is converted only when it starts
// with "PR:" and names all three in that order; links and other marks in the values
// are kept.
const TOP_FIELDS = [
  ['PR', 'note'],
  ['Test Branch', 'info'],
  ['Branch', 'success'],
];
function sliceInline(nodes, from, to) {
  const out = [];
  let at = 0;
  for (const node of nodes) {
    const text = node.type === 'text' ? node.text : ' ';
    const start = Math.max(from, at);
    const end = Math.min(to, at + text.length);
    if (node.type === 'text' && end > start) out.push({ ...node, text: text.slice(start - at, end - at) });
    at += text.length;
  }
  if (out.length) out[0].text = out[0].text.replace(/^\s+/, '');
  if (out.length) out[out.length - 1].text = out[out.length - 1].text.replace(/\s+$/, '');
  return out.filter((node) => node.text.length > 0);
}
function topFieldPanels(node) {
  if (!node || node.type !== 'paragraph' || !Array.isArray(node.content)) return null;
  if (!node.content.every((child) => child.type === 'text' || child.type === 'hardBreak')) return null;
  // Link text is masked, so a label inside it (a PR titled "Fix Test Branch: label") is no field.
  const flat = node.content
    .map((child) => (child.type !== 'text' ? ' ' : (child.marks || []).some((m) => m.type === 'link') ? '\u0000'.repeat(child.text.length) : child.text))
    .join('');
  if (!/^\s*PR:/.test(flat)) return null;
  const starts = [];
  let from = 0;
  for (const [label] of TOP_FIELDS) {
    const re = new RegExp(`(^|\\s)${label}:`, 'g');
    re.lastIndex = from;
    const match = re.exec(flat);
    if (!match) return null;
    const start = match.index + match[1].length;
    starts.push(start);
    from = start + label.length + 1;
  }
  return TOP_FIELDS.map(([label, panelType], i) => {
    const value = sliceInline(node.content, starts[i] + label.length + 1, i + 1 < starts.length ? starts[i + 1] : flat.length);
    const content = [{ type: 'text', text: `${label}:`, marks: [{ type: 'strong' }] }];
    if (value.length) content.push({ type: 'text', text: ' ' }, ...value);
    return { type: 'panel', attrs: { panelType }, content: [{ type: 'paragraph', content }] };
  });
}
if (Array.isArray(adf.content)) {
  adf.content = adf.content.flatMap((node) => topFieldPanels(node) || [node]);
}

process.stdout.write(JSON.stringify(adf));
