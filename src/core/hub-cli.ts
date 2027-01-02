import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { randomBytes } from "node:crypto";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { loadConfig, resolveSecret, writeConfigEdits, writeSecret } from "./config";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import {
  HUB_TOKEN_ENV,
  hubAccess,
  hubMachineLink,
  hubRequest,
  hubViewLink,
  isOwnerToken,
  parseMachineLink,
  type HubAccess,
} from "./hub";
import { HUB_SOURCE_DIR, STATE_HOME_PATH } from "./paths";

const WRANGLER = "wrangler@4";
const CLOUDFLARE_TOKEN_ENV = "CLOUDFLARE_API_TOKEN";
const FIRST_ANSWER_MS = 90_000;

export const HUB_USAGE = `Usage: k9 hub [command]

See the runs of your machines from anywhere, through a hub on your own Cloudflare account.

Commands:
  status             Show the hub and whether it answers (default)
  deploy [--new-key] Put the hub on your Cloudflare account, or update it.
                     --new-key makes every link and key given out so far invalid
  link               Print the private link that opens the runs in a browser
  invite <machine>   Print the link that lets another machine report its runs
  join               Connect this machine with such a link, read from standard input`;

function wranglerEnv(extra: Record<string, string>): Record<string, string | undefined> {
  const token = resolveSecret(CLOUDFLARE_TOKEN_ENV);
  return { ...process.env, ...(token ? { [CLOUDFLARE_TOKEN_ENV]: token } : {}), ...extra };
}

function signInHint(): string {
  return resolveSecret(CLOUDFLARE_TOKEN_ENV)
    ? `If it is about sign-in, Cloudflare did not accept the API token saved as ${CLOUDFLARE_TOKEN_ENV}. Replace it in ~/.k9/.env, or remove it and run "npx wrangler login".`
    : 'If it is about sign-in, run "npx wrangler login".';
}

function ownerHub(): HubAccess {
  const hub = hubAccess(loadConfig());
  if (!hub) {
    throw new Error('No hub is set up. Run "k9 hub deploy" first.');
  }
  if (!isOwnerToken(hub.token)) {
    throw new Error("This machine only reports to the hub. Run this on the machine that deployed it.");
  }
  return hub;
}

async function waitForHub(hub: HubAccess): Promise<void> {
  const deadline = Date.now() + FIRST_ANSWER_MS;
  while (true) {
    try {
      await hubRequest(hub, "GET", "hub");
      return;
    } catch (err) {
      if (Date.now() >= deadline) {
        throw new Error(`The hub is deployed at ${hub.url} but does not answer yet: ${err instanceof Error ? err.message : String(err)}`);
      }
    }
    await Bun.sleep(2000);
  }
}

function deployedUrl(eventsPath: string): string | null {
  for (const line of readFileSync(eventsPath, "utf8").split("\n").reverse()) {
    let event: { type?: unknown; targets?: unknown } | null = null;
    try {
      event = JSON.parse(line) as typeof event;
    } catch {}
    const targets = event?.type === "deploy" && Array.isArray(event.targets) ? event.targets : [];
    const target = targets.find((url): url is string => typeof url === "string" && url.startsWith("https://"));
    if (target) {
      return target.replace(/\/+$/, "");
    }
  }
  return null;
}

async function hubExists(npx: string, workDir: string): Promise<boolean> {
  const check = Bun.spawn([npx, "--yes", WRANGLER, "deployments", "list", "--json"], {
    cwd: workDir,
    env: wranglerEnv({ CI: "1", NO_COLOR: "1" }),
    stdio: ["ignore", "pipe", "pipe"],
  });
  const [stdout, stderr, exitCode] = await Promise.all([new Response(check.stdout).text(), new Response(check.stderr).text(), check.exited]);
  if (exitCode === 0) {
    return true;
  }
  const output = `${stdout}\n${stderr}`.trim();
  if (output.includes("10007")) {
    return false;
  }
  throw new Error(`${output}\n\nK9 could not look at your Cloudflare account. ${signInHint()}`);
}

export async function deployHub(): Promise<void> {
  await deploy(false);
}

async function deploy(newKey: boolean): Promise<void> {
  const npx = Bun.which("npx");
  if (!npx) {
    throw new Error("Deploying needs Node.js with npx, for Cloudflare's wrangler.");
  }
  const config = loadConfig();
  const known = resolveSecret(HUB_TOKEN_ENV);
  if (known && !isOwnerToken(known) && !newKey) {
    throw new Error("This machine reports to a hub that another machine deployed. Update the hub there.");
  }
  const workDir = mkdtempSync(join(tmpdir(), "k9-hub-"));
  const cleanUp = () => rmSync(workDir, { recursive: true, force: true });
  const interrupted = () => {
    cleanUp();
    process.exit(130);
  };
  process.on("SIGINT", interrupted);
  process.on("SIGTERM", interrupted);
  const token = known && !newKey ? known : randomBytes(32).toString("hex");
  let reported: string | null = null;
  try {
    cpSync(HUB_SOURCE_DIR, workDir, { recursive: true });
    if (!known && !newKey) {
      console.log("Looking at your Cloudflare account…");
      if (await hubExists(npx, workDir)) {
        throw new Error(
          'Your Cloudflare account has a hub already, and this machine does not have its key. On the machine that deployed it, run "k9 hub invite <name>", then run "k9 hub join" here. If that machine is gone, "k9 hub deploy --new-key" takes the hub over and makes every link and key given out so far invalid.'
        );
      }
    }
    const secrets = join(workDir, ".secrets.json");
    const events = join(workDir, ".events.json");
    writeFileSync(secrets, JSON.stringify({ HUB_OWNER_TOKEN: token }), { mode: 0o600 });
    writeFileSync(events, "");
    const wrangler = Bun.spawn([npx, "--yes", WRANGLER, "deploy", "--secrets-file", secrets], {
      cwd: workDir,
      env: wranglerEnv({ WRANGLER_OUTPUT_FILE_PATH: events }),
      stdio: ["inherit", "inherit", "inherit"],
    });
    if ((await wrangler.exited) !== 0) {
      throw new Error(
        `Cloudflare did not take the hub, see the message above. ${signInHint()} If it is about R2, turn R2 on once in the Cloudflare dashboard.`
      );
    }
    writeSecret(HUB_TOKEN_ENV, token);
    reported = deployedUrl(events);
  } finally {
    cleanUp();
    process.off("SIGINT", interrupted);
    process.off("SIGTERM", interrupted);
  }
  const url = config.hub?.url || reported;
  if (!url) {
    throw new Error("The hub is deployed, but wrangler did not report its address. Set url under [hub] in config.toml by hand.");
  }
  writeConfigEdits([{ section: "hub", key: "url", value: url }]);
  if (reported && reported !== url) {
    console.log(`\nCloudflare reports ${reported}. K9 keeps using ${url} from config.toml.`);
  }
  const hub: HubAccess = { url, token, machine: "" };
  await waitForHub(hub);
  console.log(`\nYour hub is ready. Cloud tests report to it from now on.\nOpen the runs in a browser, on your phone too (keep this link private):\n\n  ${hubViewLink(hub)}\n`);
}

async function joinHub(): Promise<void> {
  if (process.stdin.isTTY) {
    process.stdout.write('Paste the link from "k9 hub invite": ');
  }
  let input = "";
  for await (const line of console) {
    input = line.trim();
    break;
  }
  const hub = parseMachineLink(input);
  if (!hub) {
    throw new Error('That is not a link from "k9 hub invite".');
  }
  const known = resolveSecret(HUB_TOKEN_ENV);
  if (known && isOwnerToken(known)) {
    throw new Error("This machine deployed a hub of its own. Joining another one would lose its key.");
  }
  await hubRequest(hub, "GET", "hub");
  loadConfig();
  writeSecret(HUB_TOKEN_ENV, hub.token);
  writeConfigEdits([
    { section: "hub", key: "url", value: hub.url },
    { section: "hub", key: "runs", value: true },
    { section: "hub", key: "screenshots", value: true },
  ]);
  console.log(`This machine now reports its runs and their screenshots to ${hub.url} as ${hub.machine}.`);
  console.log("Set runs or screenshots to false under [hub] in config.toml to keep them here.");
}

async function status(): Promise<void> {
  const config = loadConfig();
  const hub = hubAccess(config);
  if (!hub) {
    console.log('No hub is set up. Run "k9 hub deploy" to put one on your Cloudflare account.');
    return;
  }
  const answer = await hubRequest(hub, "GET", "hub").then(
    () => "answers",
    (err: Error) => `does not answer (${err.message})`
  );
  console.log(`Hub: ${hub.url}, ${answer}`);
  console.log(`This machine: ${hub.machine}`);
  console.log(`Reports: cloud tests${config.hub?.runs ? `, runs${config.hub.screenshots ? " with screenshots" : ""}` : ""}`);
  console.log(`Tasks: ${tasksPlace(hub)}`);
}

function tasksPlace(hub: HubAccess): string {
  if (!isOwnerToken(hub.token)) {
    return "kept on this Mac";
  }
  const home = existsSync(STATE_HOME_PATH) ? readFileSync(STATE_HOME_PATH, "utf8").trim() : "";
  return home && home !== "local" ? "kept on the hub" : "in a file on this Mac. K9 moves them to the hub when its server starts next";
}

export async function runHubCommand(args: string[]): Promise<void> {
  const [command = "status", ...rest] = args;
  if (command === "-h" || command === "--help" || command === "help") {
    console.log(HUB_USAGE);
    return;
  }
  const newKey = command === "deploy" && rest.length === 1 && rest[0] === "--new-key";
  if (command === "invite" ? rest.length !== 1 : rest.length > 0 && !newKey) {
    throw new Error(HUB_USAGE);
  }
  if (DEMO_MODE) {
    throw new Error(demoUnavailableMessage("the hub"));
  }
  switch (command) {
    case "status":
      return status();
    case "deploy":
      return deploy(newKey);
    case "link":
      console.log(hubViewLink(ownerHub()));
      return;
    case "invite":
      console.log(hubMachineLink(ownerHub(), rest[0]));
      console.error(`Run "k9 hub join" on ${rest[0]} and paste this link there. It lets that machine add runs, and nothing else.`);
      return;
    case "join":
      return joinHub();
    default:
      throw new Error(HUB_USAGE);
  }
}
