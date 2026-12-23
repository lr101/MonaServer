import { spawnSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { read, trackedFiles } from './lex.mjs';

const tasks = new Set([...read('mise.toml').matchAll(/^\[tasks\.([\w-]+)\]/gm)].map((match) => match[1]));
const npmScripts = new Set(
  trackedFiles('*package.json').flatMap((path) => Object.keys(JSON.parse(read(path)).scripts ?? {})),
);
const topLevel = new Set(trackedFiles().map((path) => path.split('/')[0]));
const topLevelOfFlutterAndServer = /^(lib|test|tool|internal|cmd)\//;

const problems = [];
for (const path of trackedFiles('*.md').filter((file) => !/^flutter\/(api|ios)\/|internal\/gen\//.test(file))) {
  const lines = read(path).split('\n');
  lines.forEach((line, index) => {
    const report = (message) => problems.push(`${path}:${index + 1}: ${message}`);
    for (const [, target] of line.matchAll(/\]\((?!https?:|mailto:|#)([^)#\s]+)(?:#[^)]*)?\)/g)) {
      if (!existsSync(join(dirname(path), target))) report(`link target ${target} does not exist`);
    }
    for (const [, task] of line.matchAll(/\bmise run (?:--force )?([a-z][\w-]*)/g)) {
      if (!tasks.has(task)) report(`mise.toml has no task ${task}`);
    }
    for (const [, script] of line.matchAll(/\bnpm run ([\w:-]+)/g)) {
      if (!npmScripts.has(script)) report(`no package.json has a script ${script}`);
    }
    for (const [, file] of line.matchAll(/`([\w.-]+(?:\/[\w.-]+)+\.(?:go|dart|ts|js|mjs|sh|sql|ya?ml|md|json))`/g)) {
      const isRepositoryPath = topLevel.has(file.split('/')[0]) || topLevelOfFlutterAndServer.test(file);
      const candidates = [file, join(dirname(path), file), join('flutter', file), join('go-server', file)];
      if (isRepositoryPath && !candidates.some((candidate) => existsSync(candidate) || isIgnored(candidate))) report(`file ${file} does not exist`);
    }
  });
}

function isIgnored(path) {
  return spawnSync('git', ['check-ignore', '--quiet', path]).status === 0;
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  console.error('\nCorrect or delete the outdated text.');
  process.exit(1);
}
console.log('Docs point only to things that exist.');
