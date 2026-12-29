import { execFileSync } from 'node:child_process';
import { readFileSync, existsSync } from 'node:fs';
import { extname } from 'node:path';

const LANGUAGES = {
  '.go': { line: '//', block: true, quotes: ['`', '"', "'"], raw: '`' },
  '.dart': {
    line: '//',
    block: true,
    nested: true,
    quotes: ["'''", '"""', "'", '"'],
    rawPrefix: 'r',
    interpolated: ["'''", '"""', "'", '"'],
  },
  '.js': { line: '//', block: true, quotes: ['`', "'", '"'], interpolated: ['`'], regex: true },
  '.css': { block: true, quotes: ["'", '"'] },
  '.sql': { line: '--', block: true, quotes: ["'", '"'] },
};
for (const extension of ['.mjs', '.cjs', '.jsx', '.ts', '.tsx']) {
  LANGUAGES[extension] = LANGUAGES['.js'];
}

export const isLexed = (path) => extname(path) in LANGUAGES;

export function trackedFiles(...patterns) {
  return execFileSync('git', ['ls-files', '--cached', '--others', '--exclude-standard', '--', ...patterns], {
    encoding: 'utf8',
    maxBuffer: 1 << 26,
  })
    .split('\n')
    .filter((path) => path && existsSync(path));
}

export const read = (path) => readFileSync(path, 'utf8');

export function comments(source, path) {
  const language = LANGUAGES[extname(path)];
  const found = [];
  scan(source, 0, language, found, false);
  return found;
}

export function stripComments(source, path) {
  let output = '';
  let position = 0;
  for (const { start, end } of comments(source, path)) {
    output += source.slice(position, start) + ' '.repeat(end - start);
    position = end;
  }
  return output + source.slice(position);
}

function scan(source, start, language, found, insideInterpolation) {
  let depth = 0;
  let i = start;
  while (i < source.length) {
    const character = source[i];
    if (language.line && source.startsWith(language.line, i)) {
      const newline = source.indexOf('\n', i);
      const end = newline < 0 ? source.length : newline;
      found.push({ start: i, end, text: source.slice(i, end) });
      i = end;
    } else if (language.block && source.startsWith('/*', i)) {
      const end = blockEnd(source, i, language.nested);
      found.push({ start: i, end, text: source.slice(i, end) });
      i = end;
    } else if (language.regex && character === '/' && startsRegex(source, i)) {
      i = regexEnd(source, i);
    } else {
      const quote = language.quotes.find((candidate) => source.startsWith(candidate, i));
      if (quote) {
        i = stringEnd(source, i, quote, language, found);
      } else {
        if (insideInterpolation && character === '{') depth++;
        if (insideInterpolation && character === '}' && depth-- === 0) return i + 1;
        i++;
      }
    }
  }
  return i;
}

function blockEnd(source, start, nested) {
  let depth = 0;
  for (let i = start; i < source.length; i++) {
    if (source.startsWith('/*', i) && (nested || depth === 0)) {
      depth++;
      i++;
    } else if (source.startsWith('*/', i)) {
      depth--;
      i++;
      if (depth === 0) return i + 1;
    }
  }
  return source.length;
}

function stringEnd(source, start, quote, language, found) {
  const raw =
    quote === language.raw ||
    (language.rawPrefix && source[start - 1] === language.rawPrefix && !/\w/.test(source[start - 2] ?? ' '));
  const interpolated = !raw && language.interpolated?.includes(quote);
  const multiline = quote.length > 1 || quote === '`';
  let i = start + quote.length;
  while (i < source.length) {
    if (source.startsWith(quote, i)) return i + quote.length;
    if (source[i] === '\\' && !raw) i += 2;
    else if (interpolated && source.startsWith('${', i)) i = scan(source, i + 2, language, found, true);
    else if (source[i] === '\n' && !multiline) return i;
    else i++;
  }
  return i;
}

function startsRegex(source, index) {
  const before = source.slice(Math.max(0, index - 40), index).trimEnd();
  return /(^|[=(,:[!&|?{};>]|\b(return|typeof|case))$/.test(before) && source[index + 1] !== '>';
}

function regexEnd(source, start) {
  let inClass = false;
  for (let i = start + 1; i < source.length; i++) {
    if (source[i] === '\\') i++;
    else if (source[i] === '\n') return start + 1;
    else if (source[i] === '[') inClass = true;
    else if (source[i] === ']') inClass = false;
    else if (source[i] === '/' && !inClass) return i + 1;
  }
  return start + 1;
}
