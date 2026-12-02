#!/usr/bin/env node
// Robot door check (SEC-0 S4, backstop 1). Run in CI on every pull request and every push.
//
// Every robot (edge function) must call ONE door from supabase/functions/_shared/doors.ts before it does
// anything else: requireStaff(, requireCronSecret( or publicDoor(. This check fails the build when a robot
// folder under supabase/functions/ has no index.ts, does not import the shared doors file, or never calls a
// door. Folders starting with "_" (shared code) or "." are skipped. There is no baseline: after SEC-0 S3
// every robot has a door, so one robot without a door is a red check.
//
// Comments are removed before looking, so a door named only in a comment does not count.
// The same file lives in catl-hub and catl-order-tracker; keep the two copies identical.
//
// Usage: node scripts/check-robot-doors.mjs [functions folder]   (default: supabase/functions)

import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join, resolve } from 'node:path';

const DOORS = ['requireStaff', 'requireCronSecret', 'publicDoor'];
const DOOR_CALL = new RegExp(`\\b(${DOORS.join('|')})\\s*\\(`);
const DOOR_IMPORT = /from\s*['"]\.\.\/_shared\/doors\.ts['"]/;

// Remove /* block */ comments and // line comments. A // inside a quoted string (an https:// address) is kept,
// because a line comment is only taken when it starts the line or follows whitespace, ; , { } or ).
export function stripComments(src) {
  return src
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .split('\n')
    .map((line) => line.replace(/(^|[\s;,{}()])\/\/.*$/, '$1'))
    .join('\n');
}

export function checkRobot(name, source) {
  if (source == null) return `${name}: no index.ts (every robot folder needs one, with a door)`;
  const code = stripComments(source);
  if (!DOOR_IMPORT.test(code)) return `${name}: does not import its door from "../_shared/doors.ts"`;
  if (!DOOR_CALL.test(code)) return `${name}: never calls a door (${DOORS.map((d) => d + '(').join(', ')})`;
  return null;
}

export function checkFolder(dir) {
  const robots = readdirSync(dir)
    .filter((n) => !n.startsWith('_') && !n.startsWith('.'))
    .filter((n) => statSync(join(dir, n)).isDirectory())
    .sort();
  const problems = [];
  for (const name of robots) {
    const file = join(dir, name, 'index.ts');
    const source = existsSync(file) ? readFileSync(file, 'utf8') : null;
    const problem = checkRobot(name, source);
    if (problem) problems.push(problem);
  }
  return { robots, problems };
}

const isMain = process.argv[1] && resolve(process.argv[1]) === resolve(new URL(import.meta.url).pathname);
if (isMain) {
  const dir = process.argv[2] || 'supabase/functions';
  if (!existsSync(dir)) {
    console.error(`::error::Robot door check: folder ${dir} not found. Refusing to report an all-clear.`);
    process.exit(1);
  }
  const { robots, problems } = checkFolder(dir);
  if (robots.length === 0) {
    console.error(`::error::Robot door check: no robots found under ${dir}. Refusing to report an all-clear.`);
    process.exit(1);
  }
  if (problems.length) {
    console.error(`::error::Robot door check failed: ${problems.length} of ${robots.length} robots have no door.`);
    for (const p of problems) console.error(`  - ${p}`);
    console.error('Every robot calls requireStaff(, requireCronSecret( or publicDoor( from supabase/functions/_shared/doors.ts first.');
    process.exit(1);
  }
  console.log(`Robot door check: all ${robots.length} robots call a door (${robots.join(', ')}).`);
}
