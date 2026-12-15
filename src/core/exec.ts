import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import type { K9Config } from "./types";

export interface ExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
}

export function untrustedCodeEnv(config: K9Config): Record<string, string | undefined> {
  const env: Record<string, string | undefined> = { ...process.env };
  for (const provider of Object.values(config.dispatcher.providers)) {
    if (provider.api_key_env) {
      delete env[provider.api_key_env];
    }
  }
  delete env.GH_TOKEN;
  delete env.GITHUB_TOKEN;
  return env;
}

export async function runCommand(
  cmd: string[],
  options: { cwd?: string; timeoutMs?: number; env?: Record<string, string | undefined> } = {}
): Promise<ExecResult> {
  if (DEMO_MODE) {
    return { exitCode: 127, stdout: "", stderr: demoUnavailableMessage("external commands") };
  }
  const proc = Bun.spawn(cmd, {
    cwd: options.cwd,
    env: options.env ?? process.env,
    stdin: "ignore",
    stdout: "pipe",
    stderr: "pipe",
  });

  let timer: ReturnType<typeof setTimeout> | undefined;
  let timedOut = false;

  if (options.timeoutMs && options.timeoutMs > 0) {
    timer = setTimeout(() => {
      timedOut = true;
      try {
        proc.kill();
      } catch {}
    }, options.timeoutMs);
  }

  const [stdout, stderr, exitCode] = await Promise.all([
    new Response(proc.stdout).text(),
    new Response(proc.stderr).text(),
    proc.exited,
  ]);

  if (timer) {
    clearTimeout(timer);
  }

  if (timedOut) {
    return {
      exitCode: 124,
      stdout,
      stderr: stderr || `Command timed out after ${options.timeoutMs}ms`,
    };
  }

  return { exitCode, stdout, stderr };
}
