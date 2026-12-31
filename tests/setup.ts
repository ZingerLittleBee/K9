import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

if (!process.env.K9_HOME) {
  const testHome = mkdtempSync(join(tmpdir(), "k9-bun-test-"));
  process.env.K9_HOME = testHome;
  process.on("exit", () => {
    try {
      rmSync(testHome, { recursive: true, force: true });
    } catch {}
  });
}
