import { DEMO_MODE } from "./demo";

function escapeAppleScript(value: string): string {
  return value.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\r?\n/g, " ");
}

export function notifyMacOS(title: string, message: string, subtitle?: string): void {
  if (DEMO_MODE) {
    return;
  }
  const safeTitle = escapeAppleScript(title);
  const safeMessage = escapeAppleScript(message);
  const subClause = subtitle ? ` subtitle "${escapeAppleScript(subtitle)}"` : "";
  const script = `display notification "${safeMessage}" with title "${safeTitle}"${subClause}`;

  try {
    Bun.spawn(["osascript", "-e", script], {
      stdin: "ignore",
      stdout: "ignore",
      stderr: "ignore",
    });
  } catch {}
}
