import { describe, expect, test } from "bun:test";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { ensureBaseApp } from "../src/core/base-app";
import { parseConfig } from "../src/core/config";
import { runCommand } from "../src/core/exec";

async function git(cwd: string, ...args: string[]): Promise<string> {
  const res = await runCommand(["git", "-C", cwd, ...args], { timeoutMs: 15000 });
  if (res.exitCode !== 0) {
    throw new Error(`git ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout.trim();
}

describe("lazy baseline app cache", () => {
  test("builds lazily on miss, serves fast cache hit, and LRU-prunes keeping newest 3 SHAs", async () => {
    const dir = mkdtempSync(join(tmpdir(), "k9-base-app-test-"));
    const repoDir = join(dir, "Heeler");
    const cacheRoot = join(dir, "cache");
    try {
      await runCommand(["git", "init", "-b", "main", repoDir], { timeoutMs: 15000 });
      await git(repoDir, "config", "user.email", "test@example.com");
      await git(repoDir, "config", "user.name", "Test");

      const shas: string[] = [];
      for (let i = 1; i <= 4; i++) {
        writeFileSync(join(repoDir, "version.txt"), `v${i}\n`, "utf8");
        await git(repoDir, "add", "version.txt");
        await git(repoDir, "commit", "-m", `commit ${i}`);
        shas.push(await git(repoDir, "rev-parse", "HEAD"));
      }

      const cfg = parseConfig(`
[build_cache]
enabled = true
root = "${cacheRoot}"
enable_cas = true

[projects.demo]
name = "Demo"

[projects.demo.repos.heeler]
repo = "org/heeler"
repo_path = "${repoDir}"
platform = "ios"
`);

      let buildCalls = 0;
      const fakeBuild = async (ctx: {
        worktreeDir: string;
        derivedDir: string;
        sha: string;
      }): Promise<string> => {
        buildCalls += 1;
        const appPath = join(ctx.derivedDir, "Build", "Products", "Debug-iphonesimulator", "Heeler.app");
        mkdirSync(appPath, { recursive: true });
        const version = readFileSync(join(ctx.worktreeDir, "version.txt"), "utf8").trim();
        writeFileSync(join(appPath, "Info.plist"), `${ctx.sha}:${version}\n`, "utf8");
        return appPath;
      };

      const miss1 = await ensureBaseApp({
        config: cfg,
        repo: repoDir,
        base: shas[0],
        simDestination: "platform=iOS Simulator,id=TEST-UDID",
        buildApp: fakeBuild,
      });
      expect(miss1.hit).toBe(false);
      expect(miss1.repoKey).toBe("heeler");
      expect(buildCalls).toBe(1);
      expect(existsSync(miss1.appPath)).toBe(true);
      expect(readFileSync(join(miss1.appPath, "Info.plist"), "utf8")).toContain("v1");

      const hitStart = Date.now();
      const hit1 = await ensureBaseApp({
        config: cfg,
        repo: repoDir,
        base: shas[0],
        simDestination: "platform=iOS Simulator,id=TEST-UDID",
        buildApp: fakeBuild,
      });
      expect(hit1.hit).toBe(true);
      expect(hit1.appPath).toBe(miss1.appPath);
      expect(buildCalls).toBe(1);
      expect(Date.now() - hitStart).toBeLessThan(100);

      const miss2 = await ensureBaseApp({
        config: cfg,
        repo: repoDir,
        base: shas[1],
        buildApp: fakeBuild,
      });
      const miss3 = await ensureBaseApp({
        config: cfg,
        repo: repoDir,
        base: shas[2],
        buildApp: fakeBuild,
      });
      expect(buildCalls).toBe(3);

      const baseAppRoot = join(cacheRoot, "base-app", "heeler");
      const setAge = (sha: string, secondsAgo: number) => {
        const ts = new Date(Date.now() - secondsAgo * 1000);
        utimesSync(join(baseAppRoot, sha), ts, ts);
      };
      setAge(shas[0], 300);
      setAge(shas[1], 200);
      setAge(shas[2], 100);

      await ensureBaseApp({ config: cfg, repo: repoDir, base: shas[0], buildApp: fakeBuild });

      const miss4 = await ensureBaseApp({
        config: cfg,
        repo: repoDir,
        base: shas[3],
        buildApp: fakeBuild,
      });
      expect(miss4.hit).toBe(false);
      expect(miss4.pruned).toEqual([shas[1]]);
      expect(existsSync(join(baseAppRoot, shas[1]))).toBe(false);
      expect(existsSync(join(baseAppRoot, shas[0], "Heeler.app"))).toBe(true);
      expect(existsSync(join(baseAppRoot, shas[2], "Heeler.app"))).toBe(true);
      expect(existsSync(join(baseAppRoot, shas[3], "Heeler.app"))).toBe(true);
      expect(existsSync(miss2.appPath)).toBe(false);
      expect(existsSync(miss3.appPath)).toBe(true);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });
});
