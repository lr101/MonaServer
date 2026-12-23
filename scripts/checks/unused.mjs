import { basename, dirname, join, normalize } from 'node:path';
import { isLexed, read, stripComments, trackedFiles } from './lex.mjs';

const ALLOWED = {
  'operation deleteGroup': 'the app leaves groups instead; test cleanup and old app versions still delete them',
};

const problems = [];
const report = (name, message) => {
  if (!(name in ALLOWED)) problems.push(`${name}: ${message}`);
  usedAllowances.add(name);
};
const usedAllowances = new Set();

const code = new Map();
const load = (...patterns) =>
  trackedFiles(...patterns).map((path) => {
    if (!code.has(path)) code.set(path, isLexed(path) ? stripComments(read(path), path) : read(path));
    return [path, code.get(path)];
  });
const joined = (entries) => entries.map(([, text]) => text).join('\n');
const isGeneratedDart = (path) => /\.(g|freezed)\.dart$/.test(path);

checkDart();
checkOperations();
checkQueries();
checkTestsAssert();
for (const name of Object.keys(ALLOWED)) {
  if (!usedAllowances.has(name)) problems.push(`${name}: allowed in scripts/checks/unused.mjs but used again; remove the entry`);
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  console.error('\nDelete what is unused. If something outside this repository needs it, add it to ALLOWED in scripts/checks/unused.mjs with the reason.');
  process.exit(1);
}
console.log('No unused code found.');

function checkDart() {
  const lib = new Map(load('flutter/lib/*.dart'));
  const reached = new Set();
  const queue = ['flutter/lib/main.dart'];
  for (const [path, text] of lib) if (text.includes("@pragma('vm:entry-point')")) queue.push(path);
  while (queue.length > 0) {
    const path = queue.pop();
    if (reached.has(path) || !lib.has(path)) continue;
    reached.add(path);
    for (const uri of dartUris(lib.get(path))) {
      if (uri.startsWith('package:buff_lisa/')) queue.push(uri.replace('package:buff_lisa/', 'flutter/lib/'));
      else if (!uri.includes(':')) queue.push(normalize(join(dirname(path), uri)));
    }
  }
  for (const path of lib.keys()) if (!reached.has(path)) report(`file ${path}`, 'nothing in the app imports it');

  const declarations = [...lib].filter(([path]) => reached.has(path)).flatMap(([path, text]) => dartDeclarations(path, text));
  const byName = Map.groupBy(declarations, ({ name }) => name);
  const live = new Set();
  const pending = declarations.filter(({ name, body, isRoot }) => isRoot || name === 'main' || body.includes('vm:entry-point'));
  while (pending.length > 0) {
    const declaration = pending.pop();
    if (live.has(declaration)) continue;
    live.add(declaration);
    for (const word of new Set(declaration.body.match(/[A-Za-z_$][\w$]*/g))) {
      for (const target of byName.get(word) ?? byName.get(word.replace(/^\$/, '')) ?? []) pending.push(target);
    }
  }
  for (const declaration of declarations) {
    if (!live.has(declaration) && !isGeneratedDart(declaration.path)) {
      report(`declaration ${declaration.name} (${declaration.path})`, 'the running app never reaches it');
    }
  }

  const pubspec = read('flutter/pubspec.yaml');
  const appCode = joined([...lib]);
  const allCode = joined(load('flutter/lib/*.dart', 'flutter/test/*.dart', 'flutter/tool/*.dart'));
  const tools = new Set(['flutter', 'openapi', 'analyzer', 'build_runner', 'flutter_test', 'lint']);
  const configured = pubspec + read('flutter/analysis_options.yaml').replace(/^include:.*$/m, '');
  for (const name of pubspecSection(pubspec, 'dependencies')) {
    if (!tools.has(name) && !appCode.includes(`package:${name}/`)) report(`dependency ${name}`, 'no file in flutter/lib imports it');
  }
  for (const name of pubspecSection(pubspec, 'dev_dependencies')) {
    const isGenerator = /(_generator|_dev|_lint)$/.test(name) || configured.includes(`\n${name}:`);
    if (!tools.has(name) && !isGenerator && !allCode.includes(`package:${name}/`)) report(`dev dependency ${name}`, 'no Dart file imports it');
  }

  const assetUsers = appCode + joined(load('flutter/pubspec.yaml', 'flutter/web/*.html', 'flutter/web/*.json', 'flutter/docker', 'flutter/README.md'));
  for (const path of trackedFiles('flutter/assets')) {
    if (!assetUsers.includes(basename(path))) report(`asset ${path}`, 'no code refers to it');
  }
}

function dartUris(text) {
  return [...text.matchAll(/\b(?:import|export|part)\s+['"]([^'"]+)['"]|\bif\s*\([^)]*\)\s*['"]([^'"]+)['"]/g)].map((match) => match[1] ?? match[2]);
}

function dartDeclarations(path, text) {
  const pattern = /^(?=[^\s})])(?:@.*\n)*(?:(?:abstract|final|sealed|base|interface|mixin)\s+)*(?:(?:class|enum|mixin|typedef|extension type(?: const)?)\s+(\w+)|(extension)\b.*|(?!import|export|part|library|return|@)(?:[\w<>?,. ]+\s)(\w+)\s*[=;]|(?!import|export|part|library|return)(?:external\s+)?[A-Za-z(][^\n;={]*?(\w+)\s*(?:<[^>\n]*>)?\((?!'))/gm;
  const matches = [...text.matchAll(pattern)];
  return matches.map((match, index) => ({
    path,
    name: match[1] ?? match[3] ?? match[4] ?? 'extension',
    isRoot: Boolean(match[2]) || match[0].includes('@visibleForTesting'),
    body: text.slice(match.index, matches[index + 1]?.index ?? text.length),
  }));
}

function pubspecSection(pubspec, section) {
  const body = pubspec.split(`\n${section}:\n`)[1].split(/\n\w/)[0];
  return [...body.matchAll(/^ {2}(\w+):/gm)].map((match) => match[1]);
}

function checkOperations() {
  const clients = joined(load('flutter/lib/*.dart').filter(([path]) => !isGeneratedDart(path)));
  const paths = joined(load('admin-web/src', 'go-server/internal/handler/*.go', 'go-server/internal/handler/*.html').filter(([path]) => !/test\./.test(path)));
  let route;
  for (const line of read('api/openapi.yaml').split('\n')) {
    route = line.match(/^ {2}['"]?(\/[^'"\s]+?)['"]?:\s*$/)?.[1] ?? route;
    const operation = line.match(/^ {6}operationId: ["']?(\w+)/)?.[1];
    if (!operation) continue;
    const pathPattern = route
      .replace(/^\/api\/v\d+(\/admin(?=\/))?/, '')
      .split(/\{[^}]*\}/)
      .map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
      .join('[^/]+');
    const called = new RegExp(`\\b${operation}(WithHttpInfo)?\\b`).test(clients) || clients.includes(`'${route}'`) || new RegExp(`${pathPattern}(?![\\w/-])`).test(paths);
    if (!called) report(`operation ${operation}`, `no client in this repository calls ${route}`);
  }
}

function checkQueries() {
  const callers = joined(load('go-server/cmd/*.go', 'go-server/internal/*.go').filter(([path]) => !path.includes('/internal/gen/') && !path.endsWith('_test.go')));
  for (const path of trackedFiles('go-server/internal/db/queries/*.sql')) {
    for (const [, name] of read(path).matchAll(/^-- name: (\w+)/gm)) {
      if (!callers.includes(`.${name}(`)) report(`query ${name} (${path})`, 'no Go code runs it');
    }
  }
}

function checkTestsAssert() {
  const assertion = /\b(expect\w*|verify\w*|fail|assert)\s*(\.\w+)?\(|\bt\.(Error|Fatal|Fail|Run)\w*\(|\b(b|f)\.(Error|Fatal)|matchesGoldenFile/;
  for (const [path, text] of load('*_test.dart', '*_test.go', '*.test.mjs', '*.test.js', '*.test.jsx', '*.spec.ts')) {
    if (/\b(test|testWidgets|it)\(|\bfunc Test/.test(text) && !assertion.test(text)) {
      report(`test ${path}`, 'it asserts nothing, so it can never fail');
    }
  }
}
