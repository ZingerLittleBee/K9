const INPUT_BOX_RULE_REGEX = /^[─━═]{8,}$/;

function findInputBox(lines: string[]): { open: number; close: number } | null {
  let close = -1;
  for (let i = lines.length - 1; i >= Math.max(0, lines.length - 12); i--) {
    if (INPUT_BOX_RULE_REGEX.test(lines[i])) {
      close = i;
      break;
    }
  }
  for (let open = close - 1; open >= Math.max(0, close - 8); open--) {
    if (INPUT_BOX_RULE_REGEX.test(lines[open])) {
      return /^[>❯›]/.test(lines[open + 1] || "") ? { open, close } : null;
    }
  }
  return null;
}

export function dropCliFooter(lines: string[]): string[] {
  const box = findInputBox(lines);
  return box ? lines.slice(0, box.open) : lines;
}

export function dropCliStatusLine(screen: string): string {
  const lines = screen
    .split("\n")
    .map((line) => line.trim())
    .filter(Boolean);
  const box = findInputBox(lines);
  return (box ? lines.slice(0, box.close + 1) : lines).join("\n");
}
