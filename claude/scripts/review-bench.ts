#!/usr/bin/env bun
// review-bench.ts — give Claude, Codex and Antigravity the same code with known
// defects and count what each one finds.
//
// The cases are the ones tagged `review` under evals/, which `claude plugin
// eval` also runs. That command only drives Claude; this script sends the same
// prompts to each CLI and applies the same regex graders to the final reply. Each
// agent runs in an empty directory with its own global instructions loaded, so
// the score is for the agent as you use it.
//
// Usage:  review-bench.ts AGENT... [--runs N] [--tag TAG] [--case NAME] [--json] [--dry-run]
//         AGENT is claude, codex or agy. --tag hard runs only the harder cases.
//         --json also prints each reply, to see why a check failed.
// Every run is a real model call on your account: agents x cases x runs.
// EXIT: 0 measured (whatever the scores), 1 bad usage or a bad case file,
//       2 at least one run gave no answer (reported as an error, never scored).
// TEST: claude/scripts/tests/review-bench.test.py

import { mkdtempSync, readdirSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { parseArgs } from "node:util";

const TIMEOUT_SECONDS = 600;

type Agent = "claude" | "codex" | "agy";
type Check = { name: string; pattern: RegExp; wanted: boolean };
type Case = { name: string; prompt: string; checks: Check[] };
// An empty error means the agent gave no reason; ask() then uses the exit status.
type Answer = { ok: true; text: string } | { ok: false; error: string };
type Run =
  | { status: "scored"; case: string; agent: Agent; failed: string[]; reply: string }
  | { status: "error"; case: string; agent: Agent; error: string };

class InputError extends Error {}

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

// The prompt goes in on stdin: agy reads it only when no prompt flag is given.
const COMMANDS: Record<Agent, string[]> = {
  claude: ["claude", "-p", "--output-format", "json", "--no-session-persistence", "--tools", ""],
  codex: ["codex", "exec", "--sandbox", "read-only", "--skip-git-repo-check", "--ephemeral", "--color", "never", "-"],
  agy: ["agy", "--mode", "plan", "--sandbox", "--output-format", "json", "--print-timeout", `${TIMEOUT_SECONDS}s`],
};

const isAgent = (value: string): value is Agent => Object.hasOwn(COMMANDS, value);

function readFrontmatter(path: string): { meta: Record<string, unknown>; body: string } {
  const match = /^---\n([\s\S]*?)\n---\n?([\s\S]*)$/.exec(readFileSync(path, "utf8"));
  const meta: unknown = match ? Bun.YAML.parse(match[1] ?? "") : undefined;
  if (!match || !isRecord(meta)) throw new InputError(`${path}: no frontmatter`);
  return { meta, body: (match[2] ?? "").trim() };
}

// Only regex graders on the final reply work for every agent. The others need
// Claude's transcript or a paid judge.
function readCheck(path: string, name: string): Check | null {
  const { meta } = readFrontmatter(path);
  if (meta.type !== "regex" || (meta.target ?? "last_message") !== "last_message") return null;
  const { pattern, flags = "", match = "contains" } = meta;
  if (typeof pattern !== "string" || typeof flags !== "string") {
    throw new InputError(`${path}: pattern and flags must be strings`);
  }
  if (match !== "contains" && match !== "not_contains") {
    throw new InputError(`${path}: match must be contains or not_contains`);
  }
  return { name, pattern: new RegExp(pattern, flags), wanted: match === "contains" };
}

function loadCases(root: string, tag?: string): Case[] {
  const cases: Case[] = [];
  for (const entry of readdirSync(root, { withFileTypes: true })) {
    if (!entry.isDirectory() || entry.name === "results") continue;
    const dir = join(root, entry.name);
    const { meta, body } = readFrontmatter(join(dir, "prompt.md"));
    if (!Array.isArray(meta.tags) || !meta.tags.includes("review")) continue;
    if (tag !== undefined && !meta.tags.includes(tag)) continue;
    const checks = readdirSync(join(dir, "graders"))
      .filter((file) => file.endsWith(".md"))
      .sort()
      .map((file) => readCheck(join(dir, "graders", file), file.slice(0, -3)))
      .filter((check) => check !== null);
    if (checks.length === 0) throw new InputError(`${dir}: no regex grader on the final reply`);
    cases.push({ name: entry.name, prompt: body, checks });
  }
  return cases.sort((a, b) => a.name.localeCompare(b.name));
}

const failedChecks = (checks: Check[], reply: string): string[] =>
  checks.filter((check) => (reply.search(check.pattern) !== -1) !== check.wanted).map((check) => check.name);

function readAnswer(agent: Agent, stdout: string): Answer {
  if (agent === "codex") {
    const text = stdout.trim();
    return text ? { ok: true, text } : { ok: false, error: "" };
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(stdout);
  } catch {
    return { ok: false, error: "" };
  }
  if (!isRecord(parsed)) return { ok: false, error: "" };
  const succeeded = agent === "claude" ? parsed.is_error === false : parsed.status === "SUCCESS";
  const text = agent === "claude" ? parsed.result : parsed.response;
  if (succeeded && typeof text === "string" && text.trim()) return { ok: true, text };
  const reason = parsed.error ?? text;
  return { ok: false, error: !succeeded && typeof reason === "string" ? reason : "" };
}

async function ask(agent: Agent, prompt: string): Promise<Answer> {
  const cwd = mkdtempSync(join(tmpdir(), "review-bench-"));
  try {
    const child = Bun.spawn(COMMANDS[agent], {
      cwd,
      stdin: new Blob([prompt]),
      stdout: "pipe",
      stderr: "pipe",
      timeout: (TIMEOUT_SECONDS + 30) * 1000,
      // Lets this run from inside a Claude Code session.
      env: { ...process.env, CLAUDECODE: undefined },
    });
    const [stdout, stderr, code] = await Promise.all([
      new Response(child.stdout).text(),
      new Response(child.stderr).text(),
      child.exited,
    ]);
    const answer = readAnswer(agent, stdout);
    if (answer.ok ? code === 0 : answer.error) return answer;
    return { ok: false, error: `exit ${code}: ${stderr.trim().split("\n").at(-1) || "no usable reply"}` };
  } finally {
    rmSync(cwd, { recursive: true, force: true });
  }
}

function printTable(agents: Agent[], cases: Case[], runs: Run[]): void {
  const cell = (agent: Agent, name?: string): string => {
    const mine = runs.filter((run) => run.agent === agent && (name === undefined || run.case === name));
    const scored = mine.filter((run) => run.status === "scored");
    const errors = mine.length - scored.length;
    const passed = scored.filter((run) => run.failed.length === 0).length;
    return `${passed}/${scored.length}${errors ? ` (${errors} err)` : ""}`;
  };
  const width = Math.max(...cases.map((item) => item.name.length)) + 2;
  const row = (label: string, cells: string[]) =>
    console.log((label.padEnd(width) + cells.map((text) => text.padEnd(14)).join("")).trimEnd());
  row("CASE", agents);
  for (const item of cases) row(item.name, agents.map((agent) => cell(agent, item.name)));
  row("all", agents.map((agent) => cell(agent)));
  const notes = runs.flatMap((run) =>
    run.status === "error"
      ? [`${run.agent}  ${run.case}  error: ${run.error}`]
      : run.failed.map((check) => `${run.agent}  ${run.case}  failed: ${check}`),
  );
  if (notes.length > 0) console.log(`\n${notes.join("\n")}`);
}

async function main(): Promise<number> {
  const { values, positionals } = parseArgs({
    allowPositionals: true,
    options: {
      runs: { type: "string", default: "3" },
      tag: { type: "string" },
      case: { type: "string" },
      json: { type: "boolean", default: false },
      "dry-run": { type: "boolean", default: false },
    },
  });
  const agents = [...new Set(positionals)].filter(isAgent);
  const unknown = positionals.filter((name) => !isAgent(name));
  if (unknown.length > 0 || agents.length === 0) {
    throw new InputError(`name one or more of: ${Object.keys(COMMANDS).join(", ")}`);
  }
  if (!/^[1-9]\d?$/.test(values.runs)) throw new InputError("--runs takes a number from 1 to 99");
  const cases = loadCases(resolve(import.meta.dir, "../../evals"), values.tag).filter(
    (item) => values.case === undefined || item.name === values.case,
  );
  if (cases.length === 0) throw new InputError("no review case matches --tag and --case");
  const missing = agents.filter((agent) => Bun.which(agent) === null);
  if (missing.length > 0) throw new InputError(`not installed: ${missing.join(", ")}`);

  const count = Number(values.runs);
  console.error(`${agents.length * cases.length * count} model calls: ${agents.join(", ")} x ${cases.length} cases x ${count} runs`);
  if (values["dry-run"]) return 0;

  const measure = async (agent: Agent): Promise<Run[]> => {
    const mine: Run[] = [];
    for (const item of cases) {
      for (let i = 0; i < count; i++) {
        const answer = await ask(agent, item.prompt);
        const base = { case: item.name, agent };
        mine.push(
          answer.ok
            ? { ...base, status: "scored", failed: failedChecks(item.checks, answer.text), reply: answer.text }
            : { ...base, status: "error", error: answer.error },
        );
      }
    }
    return mine;
  };
  // Agents run side by side; each agent's own runs go one at a time.
  const runs = (await Promise.all(agents.map(measure))).flat();
  if (values.json) console.log(JSON.stringify(runs, null, 2));
  else printTable(agents, cases, runs);
  return runs.some((run) => run.status === "error") ? 2 : 0;
}

try {
  process.exitCode = await main();
} catch (error) {
  console.error(`review-bench: ${error instanceof Error ? error.message : String(error)}`);
  process.exitCode = 1;
}
