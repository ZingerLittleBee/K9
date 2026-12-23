import { existsSync, readFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { runCommand } from "./exec";

export const GIT_TIMEOUT_MS = 15000;
export const REDACTED = "[REDACTED]";

const UNCHECKABLE_PATH = /^:|["\\\x00-\x1f\x7f]/;

const SECRET_SEGMENTS = new Set([".git", ".ssh", ".aws", ".gnupg", ".docker", ".kube"]);
const SECRET_BASENAMES: RegExp[] = [
  /^\.env$/i,
  /^\.env\.(?!(?:example|sample|template|dist|defaults)$).+$/i,
  /^(?!.*(?:^|[._-])(?:example|sample|template|dist|defaults?)[._-]).+\.env$/i,
  /\.(?:pem|key|p12|pfx|p8|jks|keystore|ppk|gpg)$/i,
  /^id_(?:rsa|dsa|ecdsa|ed25519)/i,
  /^\.(?:npmrc|netrc|pypirc|pgpass|htpasswd)$/i,
  /^service[-_]?account.*\.json$/i,
  /firebase-adminsdk.*\.json$/i,
  /^(?:.*[-_.])?key\.json$/i,
  /^googleservice-info\.plist$/i,
  /^google-services\.json$/i,
  /\.tfstate(?:\.backup)?$/i,
  /^\.envrc$/i,
  /^\.dev\.vars$/i,
  /\.tfvars(?:\.json)?$/i,
  /^\.git-credentials$/i,
  /^local\.properties$/i,
  /\.keychain(?:-db)?$/i,
];
const SECRET_PREFIXED_BASENAME = /^(?:credentials|secrets?.*\.)/i;
const SOURCE_EXTENSION =
  /\.(?:swift|m|mm|h|hpp|c|cc|cpp|cs|go|rs|java|kt|kts|scala|dart|ts|tsx|mts|cts|js|jsx|mjs|cjs|vue|svelte|py|rb|php|ex|exs|tf|md|mdx)$/i;

const PRIVATE_KEY_BEGIN = /-----BEGIN [A-Z ]*PRIVATE KEY-----/g;
const PRIVATE_KEY_END = /-----END [A-Z ]*PRIVATE KEY-----/g;
const SECRET_TOKEN_PATTERNS: RegExp[] = [
  /-----BEGIN [A-Z ]*PRIVATE KEY-----(?:[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----|(?:\\+[nr]|\r?\n|[A-Za-z0-9+\/=])*)/g,
  /\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}/g,
  /\bsk-ant-[A-Za-z0-9_-]{20,}/g,
  /\bsk-(?:proj-)?[A-Za-z0-9_-]{20,}/g,
  /\bAKIA[0-9A-Z]{16}\b/g,
  /\bgh[pousr]_[A-Za-z0-9]{30,}\b/g,
  /\bgithub_pat_[A-Za-z0-9_]{30,}\b/g,
  /\bxox[abposr]-[A-Za-z0-9-]{10,}/g,
  /\bAIza[0-9A-Za-z_-]{35}\b/g,
  /\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}/g,
];
const URL_CREDENTIAL_PATTERNS: RegExp[] = [
  /\b((?:postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis|amqps?):\/\/)[^\s:@\/\\"]*:[^\s@\/\\"]+@/g,
  /\b(https?:\/\/)[^\s:@\/\\"]+:[^\s@\/\\"]+@/g,
  /\b(https?:\/\/)[A-Za-z0-9._~%-]{20,}@/g,
];
const SECRET_ARGUMENT_PATTERN =
  /((?<=^|[\s"'`])--?(?:password|passwd|passphrase|token|secret|api-?key|access-?key)\s+["']?|\b(?:Bearer|Basic)\s+|\b(?:password|passwd|passphrase|token)\s+is\s+["']?|(?:密码|口令|令牌)\s*(?:是|为|[:：])\s*["']?|\bcurl\b[^\n;|&]*?\s(?:-u|--user)\s+["']?[\w.@-]+:)([^\s"'<>\\`(),;]{6,})/gim;
const PASSWORD_OPTION_PATTERN =
  /(\b(?:sshpass|security\s+(?:unlock-keychain|create-keychain|set-keychain-password|set-key-partition-list|add-(?:generic|internet)-password|import|export))\b[^\n;|&]*?\s-[kpPw]\s*["']?)((?!-)[^\s"'<>\\`(),;]+)/g;
const APP_PASSWORD = /^[a-z]{4}(?:-[a-z]{4}){3}$/;
const SECRET_ASSIGNMENT_PATTERN =
  /\b([\w-]*?(?:password|passwd|passphrase|_pass|secret|token|api[_-]?key|private[_-]?key|access[_-]?key)[\w-]*)((?:\\?["'])?\s*(?::=|=>|[:=])\s*(?:\\?["'])?)([^\s"'<>\\`(),;]{8,})/gi;
const ENV_SECRET_NAME = /PASSWORD|PASSWD|PASSPHRASE|_PASS$|SECRET|TOKEN|API[_-]?KEY|PRIVATE[_-]?KEY|ACCESS[_-]?KEY/;
const SECRET_NAME_WORDS = new Set(["password", "passwd", "passphrase", "secret", "token", "apikey"]);
const SECRET_NAME_PAIRS = new Set(["api key", "private key", "secret key", "access key"]);
const IDENTIFIER_PATH = /^[A-Za-z_$][\w$]*(?:\.[A-Za-z_$][\w$]*)+$/;
const URL_VALUE = /^[A-Za-z][A-Za-z0-9+.-]*:\/\//;
const NUMERIC_VALUE = /^[\d_.,]+$/;
const SECRET_LIKE_CHAR = /[\d!#$%&*+=?@^~]/;
const SECRET_REFERENCE_PATTERNS: RegExp[] = [
  /^\[REDACTED\]/,
  /^\$\{/,
  /^\$[A-Za-z_]/,
  /^\{\{/,
  /^process\.env\b/,
  /^ENV\[/,
  /^import\.meta\.env\b/,
  /^os\.(?:environ|getenv)\b/,
  /^[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+$/,
];

const SECRET_DIFF_OMITTED = "[K9: diff of a secret file omitted]";
const ANSI_ESCAPE = /\x1b\[[0-9;]*[A-Za-z]/g;
const DIFF_HEADER = /^()diff --(?:git|cc|combined) (.*)$/;
const GRAPH_DIFF_HEADER = /^([*|/\\_ ]*)diff --(?:git|cc|combined) (.*)$/;
const GRAPH_COLUMNS = /^[| ]*$/;
const DIFF_BODY_LINE =
  /^(?:[ +\-@\\]|index |mode |old mode |new mode |deleted file mode |new file mode |similarity index |dissimilarity index |rename from |rename to |copy from |copy to |remerge |Binary files )/;

export function gitEnv(): Record<string, string | undefined> {
  const env: Record<string, string | undefined> = { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_PAGER: "cat" };
  delete env.GIT_EXTERNAL_DIFF;
  return env;
}

export function isSecretPath(relativePath: string): boolean {
  const segments = relativePath.split(/[\\/]+/).filter(Boolean);
  if (segments.some((segment) => SECRET_SEGMENTS.has(segment.toLowerCase()))) {
    return true;
  }
  const name = segments[segments.length - 1] ?? "";
  if (SECRET_BASENAMES.some((pattern) => pattern.test(name))) {
    return true;
  }
  return SECRET_PREFIXED_BASENAME.test(name) && !SOURCE_EXTENSION.test(name);
}

export function isSecretRevisionPath(arg: string): boolean {
  if (arg.startsWith(":/")) {
    return false;
  }
  for (let index = arg.indexOf(":"); index >= 0; index = arg.indexOf(":", index + 1)) {
    if (isSecretPath(arg.slice(index + 1))) {
      return true;
    }
  }
  return false;
}

function isSecretReference(value: string): boolean {
  return SECRET_REFERENCE_PATTERNS.some((pattern) => pattern.test(value));
}

function secretNameKind(name: string): "env" | "field" | null {
  if (!/[a-z]/.test(name)) {
    return ENV_SECRET_NAME.test(name) ? "env" : null;
  }
  const words = name
    .split(/[_-]+|(?<=[a-z0-9])(?=[A-Z])/)
    .filter(Boolean)
    .map((word) => word.toLowerCase());
  const last = words[words.length - 1] ?? "";
  const pair = words.length > 1 ? `${words[words.length - 2]} ${last}` : "";
  return SECRET_NAME_WORDS.has(last) || SECRET_NAME_PAIRS.has(pair) ? "field" : null;
}

function isSecretAssignment(name: string, separator: string, value: string): boolean {
  const kind = secretNameKind(name);
  if (!kind || isSecretReference(value) || URL_VALUE.test(value)) {
    return false;
  }
  if (kind === "env" || /["']$/.test(separator)) {
    return true;
  }
  return !IDENTIFIER_PATH.test(value) && !NUMERIC_VALUE.test(value) && SECRET_LIKE_CHAR.test(value);
}

function redactAssignments(text: string): { text: string; count: number } {
  const pattern = new RegExp(SECRET_ASSIGNMENT_PATTERN.source, SECRET_ASSIGNMENT_PATTERN.flags);
  let out = "";
  let copied = 0;
  let count = 0;
  for (let match = pattern.exec(text); match; match = pattern.exec(text)) {
    const [, name, separator, value] = match;
    const valueStart = match.index + name.length + separator.length;
    if (isSecretAssignment(name, separator, value)) {
      out += `${text.slice(copied, valueStart)}${REDACTED}`;
      copied = valueStart + value.length;
      count += 1;
    } else {
      pattern.lastIndex = valueStart;
    }
  }
  return { text: `${out}${text.slice(copied)}`, count };
}

export function redactSecrets(text: string): { text: string; count: number } {
  let count = 0;
  let out = text;
  for (const pattern of SECRET_TOKEN_PATTERNS) {
    out = out.replace(pattern, () => {
      count += 1;
      return REDACTED;
    });
  }
  for (const pattern of URL_CREDENTIAL_PATTERNS) {
    out = out.replace(pattern, (_match, scheme: string) => {
      count += 1;
      return `${scheme}${REDACTED}@`;
    });
  }
  const redactValue = (match: string, before: string, value: string, looksSecret: boolean) => {
    if (!looksSecret || isSecretReference(value)) return match;
    count += 1;
    return `${before}${REDACTED}`;
  };
  out = out.replace(SECRET_ARGUMENT_PATTERN, (match, before: string, value: string) =>
    redactValue(match, before, value, !URL_VALUE.test(value) && (SECRET_LIKE_CHAR.test(value) || APP_PASSWORD.test(value)))
  );
  out = out.replace(PASSWORD_OPTION_PATTERN, (match, before: string, value: string) => redactValue(match, before, value, true));
  const assignments = redactAssignments(out);
  return { text: assignments.text, count: count + assignments.count };
}

function lastMatchIndex(pattern: RegExp, line: string): number {
  let index = -1;
  for (const match of line.matchAll(pattern)) {
    index = match.index ?? index;
  }
  return index;
}

export function privateKeyLines(path: string): Set<number> {
  const lines = new Set<number>();
  let text: string;
  try {
    text = readFileSync(path, "utf8");
  } catch {
    return lines;
  }
  if (!text.includes("PRIVATE KEY-----")) {
    return lines;
  }
  let inside = false;
  text.split(/\r?\n/).forEach((line, index) => {
    const begin = lastMatchIndex(PRIVATE_KEY_BEGIN, line);
    const end = lastMatchIndex(PRIVATE_KEY_END, line);
    if (inside || begin >= 0) {
      lines.add(index + 1);
    }
    if (begin >= 0 || end >= 0) {
      inside = begin > end;
    }
  });
  return lines;
}

function diffHeaderPaths(rest: string): string[] {
  const paths = [rest];
  for (let index = rest.indexOf(" "); index >= 0; index = rest.indexOf(" ", index + 1)) {
    paths.push(rest.slice(0, index), rest.slice(index + 1));
  }
  return paths.map((path) => path.replace(/^"/, "").replace(/"$/, ""));
}

export function omitSecretDiffs(text: string, graph: boolean): string {
  const header = graph ? GRAPH_DIFF_HEADER : DIFF_HEADER;
  const out: string[] = [];
  let hiding = false;
  let width = 0;
  for (const line of text.replace(ANSI_ESCAPE, "").split(/\n|\0/)) {
    const match = header.exec(line);
    if (match) {
      width = match[1].length;
      hiding = diffHeaderPaths(match[2]).some((path) => isSecretPath(path));
      out.push(line);
      if (hiding) {
        out.push(`${match[1]}${SECRET_DIFF_OMITTED}`);
      }
      continue;
    }
    if (hiding) {
      const body = line.slice(width);
      if (GRAPH_COLUMNS.test(line.slice(0, width)) && (!body || DIFF_BODY_LINE.test(body))) {
        continue;
      }
      hiding = false;
    }
    out.push(line);
  }
  return out.join("\n");
}

function enclosingRepoRoots(repoRoot: string, absolutePath: string, cache: Map<string, boolean>): string[] {
  const nested: string[] = [];
  let dir = dirname(absolutePath);
  while (dir.length > repoRoot.length && dir.startsWith(`${repoRoot}/`)) {
    let isRoot = cache.get(dir);
    if (isRoot === undefined) {
      isRoot = existsSync(join(dir, ".git"));
      cache.set(dir, isRoot);
    }
    if (isRoot) {
      nested.unshift(dir);
    }
    dir = dirname(dir);
  }
  return [repoRoot, ...nested];
}

async function gitIgnoredIn(root: string, paths: string[]): Promise<Set<string> | null> {
  const res = await runCommand(
    ["git", "--no-pager", "--no-optional-locks", "-c", "core.quotepath=off", "check-ignore", "--", ...paths],
    { cwd: root, timeoutMs: GIT_TIMEOUT_MS, env: gitEnv() }
  ).catch(() => null);
  if (!res) {
    return null;
  }
  if (res.exitCode === 1) {
    return new Set();
  }
  if (res.exitCode !== 0) {
    return null;
  }
  return new Set(res.stdout.split("\n").filter(Boolean));
}

export async function visiblePaths(repoRoot: string, relativePaths: string[]): Promise<Set<string>> {
  const rootCache = new Map<string, boolean>();
  const queries = new Map<string, Set<string>>();
  const plans: Array<{ path: string; checks: Array<[string, string]> }> = [];
  for (const path of new Set(relativePaths)) {
    const absolute = join(repoRoot, path);
    const roots = enclosingRepoRoots(repoRoot, absolute, rootCache);
    const checks = roots.map((root, index): [string, string] => [root, relative(root, roots[index + 1] ?? absolute)]);
    if (checks.some(([, rel]) => UNCHECKABLE_PATH.test(rel))) continue;
    for (const [root, rel] of checks) {
      const pending = queries.get(root) ?? new Set<string>();
      pending.add(rel);
      queries.set(root, pending);
    }
    plans.push({ path, checks });
  }
  const ignored = new Map<string, Set<string> | null>();
  await Promise.all(
    [...queries].map(async ([root, rels]) => {
      ignored.set(root, await gitIgnoredIn(root, [...rels]));
    })
  );
  const visible = new Set<string>();
  for (const { path, checks } of plans) {
    if (checks.every(([root, rel]) => ignored.get(root)?.has(rel) === false)) {
      visible.add(path);
    }
  }
  return visible;
}

export async function refuseHiddenFile(repoRoot: string, relativePath: string): Promise<void> {
  if (relativePath === ".") {
    return;
  }
  if (isSecretPath(relativePath) || !(await visiblePaths(repoRoot, [relativePath])).has(relativePath)) {
    throw new Error(`K9 does not read secret or git-ignored files: ${relativePath}`);
  }
}
