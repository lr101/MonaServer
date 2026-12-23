import { read, trackedFiles } from './lex.mjs';

const pinned = Object.fromEntries(
  [...read('mise.toml').split('\n[tasks')[0].matchAll(/^(\w+) = "([^"]+)"/gm)].map((match) => [match[1], match[2]]),
);
const COPIES = [
  [/^FROM .*\bgolang:([\d.]+)/gm, 'go'],
  [/^FROM .*\bnode:([\d.]+)/gm, 'node'],
  [/^ARG FLUTTER_VERSION=(\S+)/gm, 'flutter'],
  [/^\s+flutter: ([\d.]+)$/gm, 'flutter'],
];
const SETUP_ACTIONS = /uses: (actions\/setup-(go|node)|subosito\/flutter-action)@/g;

const problems = [];
for (const path of trackedFiles('*Dockerfile*', 'codemagic.yaml')) {
  for (const [pattern, tool] of COPIES) {
    for (const [, version] of read(path).matchAll(pattern)) {
      if (version !== pinned[tool]) problems.push(`${path}: ${tool} ${version}, but mise.toml pins ${pinned[tool]}`);
    }
  }
}
const TOOL_NAMES = { Go: 'go', Flutter: 'flutter', 'Node.js': 'node' };
for (const path of trackedFiles('*.md')) {
  for (const [, name, version] of read(path).matchAll(/\b(Go|Flutter|Node\.js) (\d+\.\d+\.\d+)\b/g)) {
    if (version !== pinned[TOOL_NAMES[name]]) problems.push(`${path}: says ${name} ${version}; refer to mise.toml instead of repeating the version`);
  }
}
for (const path of trackedFiles('.github/*.yml')) {
  for (const [, action] of read(path).matchAll(SETUP_ACTIONS)) {
    problems.push(`${path}: ${action} pins its own version; use jdx/mise-action with install_args, which reads mise.toml`);
  }
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  console.error('\nSet the version from mise.toml. Dockerfiles also need the matching FLUTTER_SHA256 from https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json');
  process.exit(1);
}
console.log('Tool versions match mise.toml.');
