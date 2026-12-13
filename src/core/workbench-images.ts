import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, realpathSync, rmSync, statSync } from "node:fs";
import { basename, dirname, extname, isAbsolute, join } from "node:path";
import type { ImageContent, TextContent } from "@earendil-works/pi-ai";
import { runCommand } from "./exec";
import { WORKBENCH_IMAGES_DIR } from "./paths";
import type { WorkbenchImage } from "./types";

export const MAX_WORKBENCH_IMAGES = 10;
const MAX_SOURCE_BYTES = 20 * 1024 * 1024;
const MODEL_LONG_EDGE = 1568;
const MODEL_MAX_BYTES = 1_500_000;
const MAX_CONTEXT_IMAGES = 20;
const MAX_CONTEXT_IMAGE_BYTES = MAX_WORKBENCH_IMAGES * MODEL_MAX_BYTES;
const NAME_LIMIT = 120;
const SOURCE_EXTENSIONS = new Set([".png", ".jpg", ".jpeg", ".heic", ".heif", ".webp", ".gif", ".tiff"]);

export interface WorkbenchImageInput {
  path: string;
  name?: string;
}

export interface WorkbenchModelImage {
  path: string;
  source: string;
  name: string;
  mime_type: string;
}

export interface StoredWorkbenchImage {
  display: WorkbenchImage;
  model: WorkbenchModelImage;
}

interface ImageSource {
  path: string;
  ext: string;
  name: string;
  stem: string;
}

interface ModelEncoding {
  ext: string;
  mimeType: string;
  args: string[];
}

const PNG_ENCODING: ModelEncoding = { ext: "png", mimeType: "image/png", args: ["-s", "format", "png"] };

function jpegEncoding(quality: number): ModelEncoding {
  return {
    ext: "jpg",
    mimeType: "image/jpeg",
    args: ["-s", "format", "jpeg", "-s", "formatOptions", String(quality)],
  };
}

function sanitizeStem(raw: string): string {
  const cleaned = raw
    .replace(/[^a-zA-Z0-9._-]+/g, "-")
    .replace(/-+/g, "-")
    .replace(/^[.-]+|[.-]+$/g, "")
    .slice(0, 48);
  return cleaned || "image";
}

function validateSource(input: WorkbenchImageInput): ImageSource {
  const path = input.path.trim();
  const name = (input.name?.trim() || basename(path) || "image").slice(0, NAME_LIMIT);
  if (!isAbsolute(path)) {
    throw new Error(`Image path must be absolute: ${path}`);
  }
  if (!existsSync(path)) {
    throw new Error(`Image not found: ${name}`);
  }
  const stats = statSync(path);
  if (!stats.isFile()) {
    throw new Error(`Image is not a regular file: ${name}`);
  }
  if (stats.size > MAX_SOURCE_BYTES) {
    throw new Error(`Image exceeds 20MB: ${name}`);
  }
  const ext = extname(path).toLowerCase();
  if (!SOURCE_EXTENSIONS.has(ext)) {
    throw new Error(`Unsupported image type (${ext || "none"}): ${name}`);
  }
  return { path, ext, name, stem: sanitizeStem(basename(path, extname(path))) };
}

async function sips(args: string[]): Promise<string> {
  const result = await runCommand(["/usr/bin/sips", ...args], { timeoutMs: 30_000 });
  if (result.exitCode !== 0) {
    throw new Error((result.stderr || result.stdout).trim() || `sips exited with code ${result.exitCode}`);
  }
  return result.stdout;
}

async function probe(path: string): Promise<{ width: number; height: number; alpha: boolean }> {
  const output = await sips(["-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", path]);
  const value = (key: string) => output.match(new RegExp(`${key}:\\s*(\\S+)`))?.[1];
  const width = Number(value("pixelWidth"));
  const height = Number(value("pixelHeight"));
  if (!(width > 0 && height > 0)) {
    throw new Error("the file is not a readable image");
  }
  return { width, height, alpha: value("hasAlpha") === "yes" };
}

async function encodeForModel(
  source: string,
  base: string,
  size: { width: number; height: number; alpha: boolean }
): Promise<{ path: string; mimeType: string }> {
  const resize = Math.max(size.width, size.height) > MODEL_LONG_EDGE ? ["-Z", String(MODEL_LONG_EDGE)] : [];
  const encodings = size.alpha
    ? [PNG_ENCODING, jpegEncoding(80), jpegEncoding(60)]
    : [jpegEncoding(85), jpegEncoding(65)];
  for (const encoding of encodings) {
    const target = `${base}.model.${encoding.ext}`;
    await sips([...resize, ...encoding.args, source, "--out", target]);
    if (statSync(target).size <= MODEL_MAX_BYTES) {
      return { path: target, mimeType: encoding.mimeType };
    }
    rmSync(target, { force: true });
  }
  throw new Error("the image is too detailed to send to the model");
}

function workbenchImageDir(sessionId: string): string {
  return join(WORKBENCH_IMAGES_DIR, sessionId);
}

function storedCopy(source: ImageSource, dir: string): { original: string; model: { path: string; mimeType: string } | null } | null {
  const real = realpathSync(source.path);
  if (dirname(real) !== realpathSync(dir) || basename(real).includes(".model.")) {
    return null;
  }
  const original = join(dir, basename(real));
  const base = original.slice(0, original.length - source.ext.length);
  const models: Array<{ path: string; mimeType: string }> = [
    { path: `${base}.model.png`, mimeType: "image/png" },
    { path: `${base}.model.jpg`, mimeType: "image/jpeg" },
  ];
  return { original, model: models.find((model) => existsSync(model.path)) ?? null };
}

export async function storeWorkbenchImages(
  sessionId: string,
  inputs: WorkbenchImageInput[]
): Promise<StoredWorkbenchImage[]> {
  if (inputs.length > MAX_WORKBENCH_IMAGES) {
    throw new Error(`Attach at most ${MAX_WORKBENCH_IMAGES} images to one message`);
  }
  const sources = inputs.map(validateSource);
  if (sources.length === 0) {
    return [];
  }
  const dir = workbenchImageDir(sessionId);
  mkdirSync(dir, { recursive: true });
  const created: string[] = [];
  const stored: StoredWorkbenchImage[] = [];
  try {
    for (const source of sources) {
      try {
        const existing = storedCopy(source, dir);
        const original =
          existing?.original ??
          join(dir, `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}-${source.stem}${source.ext}`);
        if (!existing) {
          copyFileSync(source.path, original);
          created.push(original);
        }
        const size = await probe(original);
        let model = existing?.model ?? null;
        if (!model) {
          model = await encodeForModel(original, original.slice(0, original.length - source.ext.length), size);
          created.push(model.path);
        }
        stored.push({
          display: { path: original, name: source.name, width: size.width, height: size.height },
          model: { path: model.path, source: original, name: source.name, mime_type: model.mimeType },
        });
      } catch (err) {
        throw new Error(`Could not use image ${source.name}: ${err instanceof Error ? err.message : String(err)}`);
      }
    }
    return stored;
  } catch (err) {
    for (const path of created) {
      rmSync(path, { force: true });
    }
    if (readdirSync(dir).length === 0) {
      rmSync(dir, { recursive: true, force: true });
    }
    throw err;
  }
}

export function pruneWorkbenchImages(sessionId: string, referenced: Set<string>): void {
  const dir = workbenchImageDir(sessionId);
  let names: string[];
  try {
    names = readdirSync(dir);
  } catch {
    return;
  }
  const stale = names.filter((name) => !referenced.has(join(dir, name)));
  for (const name of stale) {
    rmSync(join(dir, name), { force: true });
  }
  if (stale.length === names.length) {
    rmSync(dir, { recursive: true, force: true });
  }
}

export function describeWorkbenchImages(images: WorkbenchImage[]): string {
  if (images.length === 0) return "";
  const lines = images.map((image) => {
    const size = image.width && image.height ? ` (${image.width}x${image.height})` : "";
    return `- ${image.path}${size}`;
  });
  return [
    `[Attached images] The maintainer attached ${images.length === 1 ? "this image" : `these ${images.length} images`}; you can see ${images.length === 1 ? "it" : "them"} in this message. Pass the paths in image_paths to send_followup or dispatch_adhoc when a coding agent needs to see ${images.length === 1 ? "it" : "them"}.`,
    ...lines,
  ].join("\n");
}

export function resolveWorkbenchImagePaths(sessionId: string, paths: string[]): string[] {
  if (paths.length > MAX_WORKBENCH_IMAGES) {
    throw new Error(`Pass at most ${MAX_WORKBENCH_IMAGES} image_paths`);
  }
  if (paths.length === 0) {
    return [];
  }
  const dir = workbenchImageDir(sessionId);
  const root = existsSync(dir) ? realpathSync(dir) : null;
  return paths.map((raw) => {
    let real: string | null = null;
    try {
      real = isAbsolute(raw) ? realpathSync(raw) : null;
    } catch {
      real = null;
    }
    if (!root || !real || dirname(real) !== root || !statSync(real).isFile()) {
      throw new Error(`image_paths only accepts paths listed under [Attached images] in this conversation: ${raw}`);
    }
    return real;
  });
}

export function modelImageBlocks<T extends { images: WorkbenchModelImage[] }>(
  newestFirst: T[]
): Map<T, Array<ImageContent | TextContent>> {
  let count = 0;
  let bytes = 0;
  const blocks = new Map<T, Array<ImageContent | TextContent>>();
  newestFirst.forEach((message, messageIndex) => {
    const content = message.images.map((image): ImageContent | TextContent => {
      const missing: TextContent = { type: "text", text: `(Image ${image.name} is no longer available.)` };
      let size: number;
      try {
        size = statSync(image.path).size;
      } catch {
        return missing;
      }
      const fits = count < MAX_CONTEXT_IMAGES && bytes + size <= MAX_CONTEXT_IMAGE_BYTES;
      if (!fits && messageIndex > 0) {
        return { type: "text", text: `(Image ${image.name} from an earlier message is left out to save context.)` };
      }
      let data: Buffer;
      try {
        data = readFileSync(image.path);
      } catch {
        return missing;
      }
      count += 1;
      bytes += data.length;
      return { type: "image", data: data.toString("base64"), mimeType: image.mime_type };
    });
    blocks.set(message, content);
  });
  return blocks;
}
