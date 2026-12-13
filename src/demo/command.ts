import { Database } from "bun:sqlite";
import { existsSync, mkdirSync, readdirSync, realpathSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, isAbsolute, join, relative, resolve, sep } from "node:path";
import { EXECUTABLE_PATH, K9_HOME, SOURCE_ROOT, collapseHome, expandHome } from "../core/paths";

export const DEFAULT_DEMO_HOME = "~/.k9-demo";

const SOCKET_PATH_LIMIT = 104;
const APP_PROCESS_NAME = "K9";
const LANGUAGE_PATTERN = /^[A-Za-z]{2,3}(?:[-_][A-Za-z0-9]{2,8})*$/;

export interface DemoOptions {
  home: string | null;
  app: boolean;
  lang: string | null;
}

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

function requireSourceRoot(): string {
  if (SOURCE_ROOT === null) {
    fail("`k9 demo` needs a K9 source checkout: it seeds the demo with scripts and assets from src/demo, which K9.app does not include.");
  }
  return SOURCE_ROOT;
}

function k9Command(args: string[]): string[] {
  return SOURCE_ROOT ? [process.execPath, join(SOURCE_ROOT, "src", "cli.ts"), ...args] : [EXECUTABLE_PATH, ...args];
}

function resolveDemoHome(input: string | null): string {
  const raw = (input ?? DEFAULT_DEMO_HOME).trim();
  if (!raw) {
    fail("--home needs a path");
  }
  return resolve(expandHome(raw));
}

function canonical(path: string): string {
  const absolute = resolve(path);
  let existing = absolute;
  while (!existsSync(existing)) {
    const parent = dirname(existing);
    if (parent === existing) {
      return absolute;
    }
    existing = parent;
  }
  try {
    return join(realpathSync(existing), relative(existing, absolute));
  } catch {
    return absolute;
  }
}

function contains(parent: string, child: string): boolean {
  const rel = relative(parent, child);
  return rel === "" || (rel !== ".." && !rel.startsWith(`..${sep}`) && !isAbsolute(rel));
}

function isMarked(home: string): boolean {
  return existsSync(join(home, "demo.json"));
}

function shellWord(value: string): string {
  return /^[A-Za-z0-9_@%+=:,./~-]+$/.test(value) ? value : `'${value.replace(/'/g, `'\\''`)}'`;
}

function assertNotLiveHome(home: string): void {
  const target = canonical(home);
  const label = collapseHome(home);
  const defaultHome = canonical(join(homedir(), ".k9"));
  if (target === defaultHome) {
    fail(`Refusing to use ${label} as a demo home: it is the default K9 home.`);
  }
  if (contains(defaultHome, target) || contains(target, defaultHome)) {
    fail(`Refusing to use ${label} as a demo home: it overlaps the default K9 home ${collapseHome(defaultHome)}.`);
  }
  if (isMarked(K9_HOME)) {
    return;
  }
  const cliHome = canonical(K9_HOME);
  if (target === cliHome) {
    fail(
      `Refusing to use ${label} as a demo home: it is the K9_HOME this command runs against and has no demo.json. Unset K9_HOME or pick another --home.`
    );
  }
  if (contains(cliHome, target) || contains(target, cliHome)) {
    fail(`Refusing to use ${label} as a demo home: it overlaps the K9_HOME this command runs against (${collapseHome(K9_HOME)}).`);
  }
}

function assertResettable(home: string): void {
  assertNotLiveHome(home);
  const label = collapseHome(home);
  if (existsSync(home)) {
    if (!statSync(home).isDirectory()) {
      fail(`Refusing to use ${label} as a demo home: it is not a directory.`);
    }
    if (!isMarked(home) && readdirSync(home).length > 0) {
      fail(`${label} is not a K9 demo home: it is not empty and has no demo.json. Pick another --home.`);
    }
  }
  const socketPath = join(home, "runtime", "k9.sock");
  const socketBytes = Buffer.byteLength(socketPath, "utf8");
  if (socketBytes >= SOCKET_PATH_LIMIT) {
    fail(
      `${label} is too long for a demo home: its socket path ${socketPath} is ${socketBytes} bytes, and K9.app cannot connect to a Unix socket path of ${SOCKET_PATH_LIMIT} bytes or more. Pick a shorter --home.`
    );
  }
}

function runK9Script(home: string, command: string[]): number {
  const result = Bun.spawnSync(command, {
    cwd: SOURCE_ROOT ?? home,
    env: { ...process.env, K9_HOME: home },
    stdin: "inherit",
    stdout: "inherit",
    stderr: "inherit",
  });
  return result.success ? 0 : result.exitCode || 1;
}

function stopDemoServer(home: string): void {
  const code = runK9Script(home, k9Command(["server", "stop"]));
  if (code !== 0) {
    fail(`Could not stop the K9 server of ${collapseHome(home)} (exit ${code}).`);
  }
}

function seededCounts(home: string): string | null {
  try {
    const db = new Database(join(home, "state.db"), { readwrite: true });
    try {
      const tasks = db.query("SELECT status FROM tasks").all() as { status: string }[];
      const sessions = db
        .query("SELECT COUNT(*) AS count FROM workbench_sessions WHERE status != 'archived'")
        .get() as { count: number } | null;
      const archived = tasks.filter((task) => task.status === "archived").length;
      const active = tasks.filter((task) => task.status === "running" || task.status === "awaiting_input").length;
      return `${tasks.length} tasks (${active} running or awaiting input, ${archived} archived), ${sessions?.count ?? 0} K9 Agent sessions`;
    } finally {
      db.close();
    }
  } catch {
    return null;
  }
}

function isAppRunning(): boolean {
  const result = Bun.spawnSync(["pgrep", "-x", APP_PROCESS_NAME], {
    stdin: "ignore",
    stdout: "ignore",
    stderr: "ignore",
  });
  return result.exitCode === 0;
}

function launchApp(sourceRoot: string, home: string, lang: string | null): void {
  const label = collapseHome(home);
  const appPath = join(sourceRoot, "macos", "build", "K9.app");
  if (isAppRunning()) {
    fail(
      `K9.app is already running. macOS would bring that instance forward instead of opening one on ${label}. Quit K9.app, then run \`k9 demo --app\` again.`
    );
  }
  if (!existsSync(appPath)) {
    fail(
      `K9.app is not built yet (${collapseHome(appPath)}). Build it with \`make app\` in ${collapseHome(sourceRoot)} or \`k9 app --rebuild\`, quit the app that opens, then run \`k9 demo --app\` again.`
    );
  }
  const command = ["open", "--env", `K9_HOME=${home}`, appPath];
  if (lang) {
    command.push("--args", "-AppleLanguages", `(${lang})`);
  }
  const result = Bun.spawnSync(command, { stdin: "ignore", stdout: "inherit", stderr: "inherit" });
  if (result.exitCode !== 0) {
    fail(`Failed to open ${collapseHome(appPath)} on ${label}.`);
  }
  console.log(`Opened K9.app on ${label}${lang ? ` (language ${lang})` : ""}.`);
}

export function runDemo(options: DemoOptions): void {
  const sourceRoot = requireSourceRoot();
  if (options.lang !== null && !LANGUAGE_PATTERN.test(options.lang)) {
    fail(`--lang needs a language code such as en, de or zh-Hans, got "${options.lang}".`);
  }
  if (options.lang !== null && !options.app) {
    fail("--lang only applies to the app: run `k9 demo --app --lang CODE`.");
  }
  const home = resolveDemoHome(options.home);
  const label = collapseHome(home);
  assertResettable(home);

  if (isMarked(home)) {
    stopDemoServer(home);
  }
  rmSync(home, { recursive: true, force: true });
  mkdirSync(home, { recursive: true });
  writeFileSync(join(home, "demo.json"), `${JSON.stringify({ version: 1 })}\n`, "utf8");

  console.log(`Seeding demo data into ${label}...`);
  const seedCode = runK9Script(home, [process.execPath, join(sourceRoot, "src", "demo", "seed.ts")]);
  if (seedCode !== 0) {
    fail(`Seeding ${label} failed (exit ${seedCode}). Fix the error above and run \`k9 demo\` again.`);
  }
  const counts = seededCounts(home);

  const startCode = runK9Script(home, k9Command(["server", "start"]));
  if (startCode !== 0) {
    fail(`The demo server on ${label} did not start (exit ${startCode}). See ${collapseHome(join(home, "runtime", "server.log"))}.`);
  }

  const homeFlag = home === resolveDemoHome(null) ? "" : ` --home ${shellWord(label)}`;
  console.log("");
  console.log(`Demo home: ${label}`);
  if (counts) {
    console.log(`Seeded:    ${counts}`);
  }
  console.log(`TUI:       K9_HOME=${shellWord(label)} k9`);
  console.log(`K9.app:    k9 demo --app${homeFlag}  (reseeds, then opens the app)`);
  console.log(`Stop:      k9 demo stop${homeFlag}`);

  if (options.app) {
    console.log("");
    launchApp(sourceRoot, home, options.lang);
  }
}

export function stopDemo(input: string | null): void {
  const home = resolveDemoHome(input);
  const label = collapseHome(home);
  assertNotLiveHome(home);
  if (!existsSync(home)) {
    fail(`No demo home at ${label}.`);
  }
  if (!isMarked(home)) {
    fail(`${label} is not a K9 demo home: it has no demo.json.`);
  }
  stopDemoServer(home);
}
