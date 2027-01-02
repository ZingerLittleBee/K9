import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";
import { DEMO_MODE } from "../core/demo";
import { CONFIG_PATH, DB_PATH, ENV_PATH, K9_HOME, STORE_PATH } from "../core/paths";
import { SeedContext } from "./context";
import { seedIosActive } from "./scenario/ios-active";
import { seedIosBacklog } from "./scenario/ios-backlog";
import { seedIssues } from "./scenario/issues";
import { seedPlatform } from "./scenario/platform";
import { seedServices } from "./scenario/services";
import { seedWorkbench } from "./scenario/workbench";
import { PROJECTS, demoConfigToml, demoEnvFile } from "./world";

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

if (resolve(K9_HOME) === resolve(homedir(), ".k9")) {
  fail("Refusing to seed demo data into the default K9 home.");
}
if (!DEMO_MODE) {
  fail(`${K9_HOME} has no demo.json marker; run \`k9 demo\` instead.`);
}
if (existsSync(DB_PATH) || existsSync(STORE_PATH)) {
  fail(`${K9_HOME} already has demo data; run \`k9 demo\` to reset it.`);
}

writeFileSync(CONFIG_PATH, demoConfigToml(K9_HOME), "utf8");
writeFileSync(ENV_PATH, demoEnvFile(), { encoding: "utf8", mode: 0o600 });
for (const project of PROJECTS) {
  for (const repo of project.repos) {
    mkdirSync(join(K9_HOME, "repos", repo.key, ".git"), { recursive: true });
  }
}

const ctx = new SeedContext();
seedIosActive(ctx);
seedIosBacklog(ctx);
seedServices(ctx);
seedIssues(ctx);
seedWorkbench(ctx);
seedPlatform(ctx);
ctx.finalize();
