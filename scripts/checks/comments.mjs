import { writeFileSync } from 'node:fs';
import { comments, isLexed, read, trackedFiles } from './lex.mjs';

const EXCLUDED = [
  /^go-server\/internal\/gen\//,
  /^flutter\/lib\/firebase_options\.dart$/,
  /^go-server\/generator-templates\//,
  /^go-server\/internal\/db\/migrations\//,
  /^go-server\/internal\/handler\/static\//,
  /^flutter\/api\//,
  /^flutter\/(android|ios|linux|macos|windows|web|generator-templates)\//,
  /\.g\.dart$/,
];
const DIRECTIVE =
  /^(\/\/(go|lint|nolint)\b|\/\/ ignore(_for_file)?: \w|\/\/ @dart|\/\/ @ts-|(\/\/|\/\*) (eslint|prettier|global|@vite)|\/\/\/ <reference|-- name: \w)/;
const LICENSE = /\b(SPDX-License-Identifier|Copyright)\b|^\/\/ Generated from .* Do not edit\./;
const EXTERNAL = /^(\/\/|--|\/\*) External: \S/;
const LINK = /https:\/\/\S+|\bRFC ?\d{3,}/;

const fix = process.argv.includes('--fix');
let count = 0;
for (const path of trackedFiles().filter((file) => isLexed(file) && !EXCLUDED.some((pattern) => pattern.test(file)))) {
  const source = read(path);
  const removed = blocks(source, comments(source, path)).filter(({ text }) => !isAllowed(text));
  count += removed.length;
  if (removed.length === 0) continue;
  if (fix) {
    writeFileSync(path, remove(source, removed));
  } else {
    for (const { start, text } of removed) {
      console.error(`${path}:${source.slice(0, start).split('\n').length}: ${text.split('\n')[0].slice(0, 100)}`);
    }
  }
}
if (count > 0 && !fix) {
  console.error(`
${count} comments restate or explain our own code. Rename, extract or test instead, then run: mise run fix-comments
Only these stay: tool directives, licenses, links to an issue or RFC, and
"External: <what outside this repository forces this>".`);
  process.exit(1);
}
console.log(fix ? `Removed ${count} comments.` : 'No comments that explain our own code.');

function isAllowed(text) {
  return DIRECTIVE.test(text) || LICENSE.test(text) || EXTERNAL.test(text) || LINK.test(text);
}

function blocks(source, found) {
  const merged = [];
  for (const comment of found) {
    const previous = merged.at(-1);
    const isLine = (text) => /^(\/\/|--)/.test(text) && !DIRECTIVE.test(text);
    const between = previous && source.slice(previous.end, comment.start);
    const ownLine = /(^|\n)[ \t]*$/.test(source.slice(0, comment.start));
    if (previous && previous.ownLine && isLine(previous.text) && isLine(comment.text) && /^\n[ \t]*$/.test(between)) {
      previous.end = comment.end;
      previous.text = source.slice(previous.start, comment.end);
    } else {
      merged.push({ ...comment, ownLine });
    }
  }
  return merged;
}

function remove(source, removed) {
  let output = '';
  let position = 0;
  for (const { start, end, ownLine } of removed) {
    let from = start;
    let to = end;
    while (/[ \t]/.test(source[from - 1] ?? '')) from--;
    const endsLine = source[to] === '\n' || to === source.length;
    if (ownLine && endsLine) to++;
    else if (!endsLine) from = start;
    output += source.slice(position, from);
    position = to;
  }
  return output + source.slice(position);
}
