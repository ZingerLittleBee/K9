import { mkdirSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { SCREEN_ASSETS, type ScreenAsset } from "../world";

const CHROME = process.env.K9_DEMO_CHROME ?? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const ASSETS_DIR = join(import.meta.dir, "..", "assets");
const CONCURRENCY = 4;

interface Device {
  width: number;
  height: number;
  scale: number;
}

interface Screen {
  page: string;
  variant?: string;
  device: Device;
}

const IPHONE_17_PRO: Device = { width: 402, height: 874, scale: 3 };
const IPAD_PRO_13: Device = { width: 1032, height: 1376, scale: 2 };

const SCREENS: Record<ScreenAsset, Screen> = {
  "reminders-duplicate.png": { page: "reminders.html", variant: "duplicate", device: IPHONE_17_PRO },
  "reminders-fixed.png": { page: "reminders.html", variant: "fixed", device: IPHONE_17_PRO },
  "plant-detail-before.png": { page: "plant-detail.html", variant: "before", device: IPHONE_17_PRO },
  "plant-detail-after.png": { page: "plant-detail.html", variant: "after", device: IPHONE_17_PRO },
  "photo-grid.png": { page: "photo-grid.html", device: IPHONE_17_PRO },
  "notification-prompt.png": { page: "notification-prompt.html", device: IPHONE_17_PRO },
  "import-stuck.png": { page: "import-stuck.html", device: IPHONE_17_PRO },
  "streak-before.png": { page: "streak.html", variant: "before", device: IPHONE_17_PRO },
  "streak-after.png": { page: "streak.html", variant: "after", device: IPHONE_17_PRO },
  "home.png": { page: "home.html", device: IPHONE_17_PRO },
  "rooms-filter.png": { page: "rooms-filter.html", device: IPHONE_17_PRO },
  "settings.png": { page: "settings.html", device: IPHONE_17_PRO },
  "ipad-home.png": { page: "ipad-home.html", device: IPAD_PRO_13 },
};

function pngSize(path: string): { width: number; height: number } {
  const bytes = readFileSync(path);
  return { width: bytes.readUInt32BE(16), height: bytes.readUInt32BE(20) };
}

async function render(asset: ScreenAsset): Promise<void> {
  const { page, variant, device } = SCREENS[asset];
  const url = pathToFileURL(join(import.meta.dir, page));
  if (variant) url.searchParams.set("v", variant);
  const out = join(ASSETS_DIR, asset);
  const profile = mkdtempSync(join(tmpdir(), "k9-demo-chrome-"));
  try {
    const proc = Bun.spawn(
      [
        CHROME,
        "--headless",
        `--user-data-dir=${profile}`,
        "--no-first-run",
        "--no-default-browser-check",
        "--disable-extensions",
        "--hide-scrollbars",
        "--force-color-profile=srgb",
        `--force-device-scale-factor=${device.scale}`,
        `--window-size=${device.width},${device.height}`,
        "--virtual-time-budget=3000",
        `--screenshot=${out}`,
        url.href,
      ],
      { stdout: "ignore", stderr: "pipe" }
    );
    const code = await proc.exited;
    if (code !== 0) {
      const stderr = await new Response(proc.stderr).text();
      throw new Error(`Chrome exited with ${code} while rendering ${asset}\n${stderr}`);
    }
  } finally {
    rmSync(profile, { recursive: true, force: true });
  }
  const size = pngSize(out);
  const expected = { width: device.width * device.scale, height: device.height * device.scale };
  if (size.width !== expected.width || size.height !== expected.height) {
    throw new Error(`${asset} is ${size.width}x${size.height}, expected ${expected.width}x${expected.height}`);
  }
  console.log(`${asset} ${size.width}x${size.height}`);
}

const requested = process.argv.slice(2).map((name) => (name.endsWith(".png") ? name : `${name}.png`));
const unknown = requested.filter((name) => !(SCREEN_ASSETS as readonly string[]).includes(name));
if (unknown.length > 0) {
  throw new Error(`Unknown screen ${unknown.join(", ")}; expected one of ${SCREEN_ASSETS.join(", ")}`);
}

const queue: ScreenAsset[] = requested.length > 0 ? (requested as ScreenAsset[]) : [...SCREEN_ASSETS];
mkdirSync(ASSETS_DIR, { recursive: true });
await Promise.all(
  Array.from({ length: CONCURRENCY }, async () => {
    for (let asset = queue.shift(); asset; asset = queue.shift()) {
      await render(asset);
    }
  })
);
