const ESC = "\u001b[";
const RESET = `${ESC}0m`;
const BOLD = `${ESC}1m`;
const DIM = `${ESC}2m`;
const ITALIC = `${ESC}3m`;

function fg(code: number): string {
  return `${ESC}38;5;${code}m`;
}

const ORANGE = fg(209);
const GREEN = fg(114);
const RED = fg(203);
const GREY = fg(245);
const DARK = fg(240);
const BLUE = fg(110);
const YELLOW = fg(179);
const PURPLE = fg(141);
const CYAN = fg(80);

export const TERMINAL_WIDTH = 92;

function visibleLength(text: string): number {
  return Array.from(text.replace(/\u001b\[[0-9;?]*[ -/]*[@-~]/g, "")).length;
}

function pad(text: string, width: number): string {
  const missing = width - visibleLength(text);
  return missing > 0 ? text + " ".repeat(missing) : text;
}

function clip(text: string, width: number): string {
  const chars = Array.from(text);
  return chars.length > width ? `${chars.slice(0, width - 1).join("")}…` : text;
}

function box(lines: string[], color: string, width = TERMINAL_WIDTH): string[] {
  const inner = width - 4;
  return [
    `${color}╭${"─".repeat(width - 2)}╮${RESET}`,
    ...lines.map((line) => `${color}│${RESET} ${pad(line, inner)} ${color}│${RESET}`),
    `${color}╰${"─".repeat(width - 2)}╯${RESET}`,
  ];
}

export type ClaudeStep =
  | { kind: "say"; text: string }
  | { kind: "tool"; name: string; arg: string; result?: string[]; error?: boolean }
  | { kind: "todos"; items: Array<{ text: string; state: "done" | "active" | "pending" }> }
  | { kind: "user"; text: string };

export interface ClaudeScreenOptions {
  cwd: string;
  instruction: string;
  steps: ClaudeStep[];
  spinner?: { verb: string; elapsed: string; tokens: string };
  question?: { title: string; options: string[]; selected?: number };
}

function wrap(text: string, width: number): string[] {
  const out: string[] = [];
  for (const paragraph of text.split("\n")) {
    let line = "";
    for (const word of paragraph.split(" ")) {
      if (visibleLength(line) + visibleLength(word) + 1 > width && line) {
        out.push(line);
        line = word;
      } else {
        line = line ? `${line} ${word}` : word;
      }
    }
    out.push(line);
  }
  return out;
}

export function claudeScreen(options: ClaudeScreenOptions): string {
  const lines: string[] = [];
  lines.push(
    ...box(
      [
        `${ORANGE}✻${RESET} ${BOLD}Welcome to Claude Code${RESET}`,
        "",
        `${GREY}  /help for help, /status for your current setup${RESET}`,
        "",
        `${GREY}  cwd: ${clip(options.cwd, TERMINAL_WIDTH - 12)}${RESET}`,
      ],
      ORANGE
    )
  );
  lines.push("");
  lines.push(...wrap(`${GREY}>${RESET} ${options.instruction}`, TERMINAL_WIDTH - 2).map((l, i) => (i === 0 ? l : `  ${l}`)));
  for (const step of options.steps) {
    lines.push("");
    switch (step.kind) {
      case "say":
        wrap(step.text, TERMINAL_WIDTH - 4).forEach((line, index) => {
          lines.push(index === 0 ? `${RESET}⏺ ${line}` : `  ${line}`);
        });
        break;
      case "user":
        wrap(step.text, TERMINAL_WIDTH - 4).forEach((line, index) => {
          lines.push(index === 0 ? `${GREY}>${RESET} ${line}` : `  ${line}`);
        });
        break;
      case "tool": {
        const dot = step.error ? RED : GREEN;
        lines.push(`${dot}⏺${RESET} ${BOLD}${step.name}${RESET}(${clip(step.arg, TERMINAL_WIDTH - step.name.length - 6)})`);
        const result = step.result ?? [];
        result.forEach((line, index) => {
          const prefix = index === 0 ? `  ${GREY}⎿${RESET}  ` : "     ";
          const color = step.error ? RED : GREY;
          lines.push(`${prefix}${color}${clip(line, TERMINAL_WIDTH - 6)}${RESET}`);
        });
        break;
      }
      case "todos":
        lines.push(`${GREEN}⏺${RESET} ${BOLD}Update Todos${RESET}`);
        step.items.forEach((item, index) => {
          const prefix = index === 0 ? `  ${GREY}⎿${RESET}  ` : "     ";
          if (item.state === "done") lines.push(`${prefix}${GREEN}☒${RESET} ${DARK}${item.text}${RESET}`);
          else if (item.state === "active") lines.push(`${prefix}${BLUE}☐${RESET} ${BOLD}${item.text}${RESET}`);
          else lines.push(`${prefix}${GREY}☐ ${item.text}${RESET}`);
        });
        break;
    }
  }
  if (options.question) {
    lines.push("");
    lines.push(
      ...box(
        [
          `${BOLD}${options.question.title}${RESET}`,
          "",
          ...options.question.options.map((option, index) =>
            index === (options.question?.selected ?? 0)
              ? `${BLUE}❯ ${index + 1}. ${option}${RESET}`
              : `  ${GREY}${index + 1}.${RESET} ${option}`
          ),
        ],
        BLUE
      )
    );
  }
  if (options.spinner) {
    lines.push("");
    lines.push(
      `${ORANGE}✶${RESET} ${ORANGE}${options.spinner.verb}…${RESET} ${GREY}(${options.spinner.elapsed} · ↓ ${options.spinner.tokens} tokens · esc to interrupt)${RESET}`
    );
  }
  lines.push("");
  lines.push(...box([`${GREY}>${RESET} `], DARK));
  lines.push(`  ${PURPLE}⏵⏵ bypass permissions on${RESET} ${GREY}(shift+tab to cycle)${RESET}`);
  return `${ESC}?25l${ESC}2J${ESC}H${lines.join("\r\n")}`;
}

export type AgyStep =
  | { kind: "say"; text: string }
  | { kind: "tool"; title: string; detail?: string; result?: string[]; failed?: boolean }
  | { kind: "plan"; items: Array<{ text: string; done: boolean }> };

export interface AgyScreenOptions {
  workspace: string;
  model: string;
  steps: AgyStep[];
  working?: string;
}

export function agyScreen(options: AgyScreenOptions): string {
  const lines: string[] = [];
  lines.push(`${CYAN}${BOLD}◆ Antigravity${RESET} ${GREY}· ${options.model} · ${clip(options.workspace, TERMINAL_WIDTH - 40)}${RESET}`);
  lines.push(`${DARK}${"─".repeat(TERMINAL_WIDTH)}${RESET}`);
  for (const step of options.steps) {
    lines.push("");
    switch (step.kind) {
      case "say":
        wrap(step.text, TERMINAL_WIDTH - 4).forEach((line, index) => {
          lines.push(index === 0 ? `${CYAN}◆${RESET} ${line}` : `  ${line}`);
        });
        break;
      case "tool": {
        const mark = step.failed ? `${RED}✗${RESET}` : `${GREEN}✓${RESET}`;
        lines.push(`${mark} ${BOLD}${clip(step.title, TERMINAL_WIDTH - 4)}${RESET}`);
        if (step.detail) lines.push(`  ${GREY}${clip(step.detail, TERMINAL_WIDTH - 4)}${RESET}`);
        for (const line of step.result ?? []) {
          lines.push(`  ${DARK}│${RESET} ${GREY}${clip(line, TERMINAL_WIDTH - 6)}${RESET}`);
        }
        break;
      }
      case "plan":
        lines.push(`${YELLOW}▸ Plan${RESET}`);
        for (const item of step.items) {
          lines.push(item.done ? `  ${GREEN}●${RESET} ${DARK}${item.text}${RESET}` : `  ${GREY}○ ${item.text}${RESET}`);
        }
        break;
    }
  }
  if (options.working) {
    lines.push("");
    lines.push(`${CYAN}⠹${RESET} ${ITALIC}${options.working}${RESET}`);
  }
  lines.push("");
  lines.push(`${DARK}${"─".repeat(TERMINAL_WIDTH)}${RESET}`);
  lines.push(`${GREY}›${RESET} `);
  return `${ESC}?25l${ESC}2J${ESC}H${lines.join("\r\n")}`;
}

export interface ShellLine {
  command?: string;
  output?: string[];
}

export function shellScreen(options: { cwd: string; branch?: string; lines: ShellLine[] }): string {
  const prompt = `${CYAN}${options.cwd}${RESET}${options.branch ? ` ${PURPLE}${options.branch}${RESET}` : ""}\r\n${GREEN}❯${RESET} `;
  const out: string[] = [];
  for (const line of options.lines) {
    if (line.command !== undefined) out.push(`${prompt}${line.command}`);
    for (const text of line.output ?? []) out.push(text);
  }
  out.push(prompt);
  return `${ESC}2J${ESC}H${out.join("\r\n")}`;
}

export const ansi = { RESET, BOLD, DIM, GREEN, RED, GREY, BLUE, YELLOW, ORANGE, PURPLE, CYAN, fg };
