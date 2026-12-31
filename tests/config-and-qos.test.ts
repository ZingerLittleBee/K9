import { describe, expect, test } from "bun:test";
import { existsSync, mkdtempSync, rmSync } from "node:fs";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";
import { defaultConfig, parseConfig, resolveSimBuildFlags, resolveXcodeCasPath } from "../src/core/config";
import { wrapLowPriorityCommand } from "../src/core/exec";
import { runShell } from "../src/core/shell";

describe("build cache and simulator flags", () => {
  test("omits COMPILATION_CACHE_CAS_PATH when cas_path is unset and emits fast sim flags", () => {
    const cfg = defaultConfig();
    const flags = resolveSimBuildFlags(cfg);
    expect(resolveXcodeCasPath(cfg)).toBe("");
    expect(flags).toContain("COMPILATION_CACHE_ENABLE_CACHING=YES");
    expect(flags).not.toContain("COMPILATION_CACHE_CAS_PATH=");
    expect(flags).toContain("SWIFT_EMIT_LOC_STRINGS=NO");
    expect(flags).toContain("ENABLE_PREVIEWS=NO");
    expect(flags).toContain("ENABLE_DEBUG_DYLIB=NO");
    expect(flags).not.toContain("GCC_GENERATE_DEBUGGING_SYMBOLS");
  });

  test("expands tilde and emits COMPILATION_CACHE_CAS_PATH when cas_path is configured", () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-cas-test-"));
    try {
      const casDir = join(dir, "CompilationCache");
      const cfg = parseConfig(`
[build_cache]
enabled = true
enable_cas = true
cas_path = "${casDir}"
`);
      expect(resolveXcodeCasPath(cfg)).toBe(casDir);
      expect(existsSync(casDir)).toBe(true);
      const flags = resolveSimBuildFlags(cfg);
      expect(flags).toContain(`COMPILATION_CACHE_CAS_PATH=${casDir}`);
      expect(flags).toContain("COMPILATION_CACHE_ENABLE_CACHING=YES");
      expect(flags).toContain("SWIFT_EMIT_LOC_STRINGS=NO ENABLE_PREVIEWS=NO ENABLE_DEBUG_DYLIB=NO");
      expect(flags).not.toContain("GCC_GENERATE_DEBUGGING_SYMBOLS");

      const tildeCfg = parseConfig(`
[build_cache]
enabled = false
enable_cas = true
cas_path = "~/Library/Caches/HeelerBuild/CompilationCache"
`);
      expect(tildeCfg.build_cache.cas_path).toBe(
        join(homedir(), "Library/Caches/HeelerBuild/CompilationCache")
      );
      expect(resolveSimBuildFlags(tildeCfg)).toBe(
        "SWIFT_EMIT_LOC_STRINGS=NO ENABLE_PREVIEWS=NO ENABLE_DEBUG_DYLIB=NO"
      );
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});

describe("low priority child execution", () => {
  test("wraps commands with utility QoS and nice without background flag", () => {
    const wrapped = wrapLowPriorityCommand(["echo", "hello world", "'quoted'"]);
    if (process.platform === "darwin" && existsSync("/usr/sbin/taskpolicy")) {
      expect(wrapped.slice(0, 3)).toEqual(["/usr/sbin/taskpolicy", "-c", "utility"]);
      expect(wrapped).not.toContain("-b");
    }
    if (existsSync("/usr/bin/nice")) {
      const niceIdx = wrapped.indexOf("/usr/bin/nice");
      expect(niceIdx).toBeGreaterThanOrEqual(0);
      expect(wrapped.slice(niceIdx, niceIdx + 3)).toEqual(["/usr/bin/nice", "-n", "10"]);
    }
    expect(wrapped.slice(-3)).toEqual(["echo", "hello world", "'quoted'"]);
  });

  test("runShell preserves quoting, exit codes, and applies nice", async () => {
    const res = await runShell({
      command: `printf '%s:%s' "a b" "$(ps -o ni= -p $$ | tr -d ' ')"`,
      cwd: tmpdir(),
      timeoutSeconds: 10,
    });
    expect(res.exit_code).toBe(0);
    const [prefix, niceVal] = res.output.trim().split(":");
    expect(prefix).toBe("a b");
    expect(Number(niceVal)).toBeGreaterThanOrEqual(10);

    const fail = await runShell({
      command: "exit 7",
      cwd: tmpdir(),
      timeoutSeconds: 10,
    });
    expect(fail.exit_code).toBe(7);
  });
});
