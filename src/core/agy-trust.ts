import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";

function agySettingsPath(): string {
  return join(homedir(), ".gemini", "antigravity-cli", "settings.json");
}

function updateTrustedWorkspaces(update: (current: string[]) => string[] | null): boolean {
  const path = agySettingsPath();
  if (!existsSync(path)) {
    return false;
  }
  let settings: Record<string, unknown>;
  try {
    const parsed = JSON.parse(readFileSync(path, "utf8")) as unknown;
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return false;
    }
    settings = parsed as Record<string, unknown>;
  } catch {
    return false;
  }
  const raw = settings.trustedWorkspaces;
  if (raw !== undefined && !Array.isArray(raw)) {
    return false;
  }
  const current = (raw || []).filter((entry): entry is string => typeof entry === "string");
  const next = update(current);
  if (!next) {
    return false;
  }
  settings.trustedWorkspaces = next;
  const tempPath = `${path}.k9-${process.pid}.tmp`;
  try {
    writeFileSync(tempPath, `${JSON.stringify(settings, null, 2)}\n`, "utf8");
    renameSync(tempPath, path);
    return true;
  } catch {
    return false;
  }
}

export function trustAgyWorkspace(workspace: string): boolean {
  const target = resolve(workspace);
  return updateTrustedWorkspaces((current) => (current.includes(target) ? null : [...current, target]));
}

export function untrustAgyWorkspace(workspace: string): boolean {
  const target = resolve(workspace);
  return updateTrustedWorkspaces((current) =>
    current.includes(target) ? current.filter((entry) => entry !== target) : null
  );
}
