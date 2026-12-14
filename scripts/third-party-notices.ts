import { existsSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import { parseArgs } from "node:util";
import { k9BundleOptions, repoRoot } from "./k9-bundle.ts";

type Component = {
  name: string;
  version: string;
  source: string;
  license: string;
  notes?: string[];
  files: string[];
};

type Section = {
  title: string;
  intro?: string[];
  components: Component[];
};

type Manifest = {
  pins: {
    bun: string;
    swiftPackages: Record<string, string>;
    swiftArtifacts: Record<string, string>;
  };
  sections: Section[];
  npm: Record<string, { source: string; files: string[] }>;
};

type LicenseText = { label: string; text: string };

type Entry = {
  name: string;
  version: string;
  source?: string;
  license: string;
  notes: string[];
  texts: LicenseText[];
};

const THIRD_PARTY = join(repoRoot, "third-party");
const LICENSES = join(THIRD_PARTY, "licenses");
const MANIFEST = join(THIRD_PARTY, "notices.json");
const REPOSITORY = "https://github.com/ZingerLittleBee/K9";
const LICENSE_FILE = /^(licen[cs]e|copying|unlicense)([-_.].*)?$/i;
const NOTICE_FILE = /^(notice|third[-_]party[-_]notices)([-_.].*)?$/i;
const RULE = "=".repeat(80);

const errors: string[] = [];
const warnings: string[] = [];

function fail(message: string): never {
  console.error(`error: ${message}`);
  process.exit(1);
}

const { values } = parseArgs({
  args: process.argv.slice(2),
  options: {
    version: { type: "string" },
    out: { type: "string" },
    "swift-packages": { type: "string" },
  },
  strict: true,
});

if (!values.version || !values.out) {
  fail("usage: bun scripts/third-party-notices.ts --version <X.Y.Z> --out <file> [--swift-packages <SourcePackages dir>]");
}
if (!/^\d+\.\d+\.\d+$/.test(values.version)) {
  fail(`--version must look like X.Y.Z, got "${values.version}"`);
}
const version = values.version;
const outfile = resolve(values.out);

const manifest = JSON.parse(readFileSync(MANIFEST, "utf8")) as Manifest;
const usedLicenseFiles = new Set<string>();

function readLicense(file: string, owner: string): LicenseText | undefined {
  const path = join(LICENSES, file);
  if (!existsSync(path) || !statSync(path).isFile()) {
    errors.push(`${owner}: third-party/licenses/${file} does not exist`);
    return undefined;
  }
  const text = readFileSync(path, "utf8").trim();
  if (!text) {
    errors.push(`${owner}: third-party/licenses/${file} is empty`);
    return undefined;
  }
  usedLicenseFiles.add(file);
  return { label: file.split("/").pop()!, text };
}

function checkBun() {
  if (Bun.version !== manifest.pins.bun) {
    errors.push(
      `this build uses Bun ${Bun.version}, but third-party/notices.json describes Bun ${manifest.pins.bun}; ` +
        `update the k9 helper section (Bun's LICENSE.md, the WebKit and TinyCC commits, the linked libraries and the Rust crates in Cargo.lock at bun-v${Bun.version}) and pins.bun`,
    );
  }
}

type WorkspaceState = {
  object: {
    dependencies: { packageRef: { identity: string }; state: { checkoutState?: { revision?: string; version?: string } } }[];
    artifacts: { targetName: string; source: { url?: string } }[];
  };
};

function checkSwiftPackages(directory: string) {
  const statePath = join(resolve(directory), "workspace-state.json");
  if (!existsSync(statePath)) {
    errors.push(`${statePath} does not exist; resolve the Swift packages first`);
    return;
  }
  const state = JSON.parse(readFileSync(statePath, "utf8")) as WorkspaceState;
  const pinnedPackages = new Map(Object.entries(manifest.pins.swiftPackages));
  for (const dependency of state.object.dependencies) {
    const identity = dependency.packageRef.identity;
    const checkout = dependency.state.checkoutState ?? {};
    const resolved = checkout.version ?? checkout.revision ?? "unknown";
    const pinned = pinnedPackages.get(identity);
    pinnedPackages.delete(identity);
    if (pinned === undefined) {
      errors.push(`Swift package ${identity} ${resolved} is not described in third-party/notices.json; add it with its license and to pins.swiftPackages`);
    } else if (pinned !== checkout.version && pinned !== checkout.revision) {
      errors.push(`Swift package ${identity} resolved to ${resolved}, but third-party/notices.json describes ${pinned}; update its entry and pins.swiftPackages`);
    }
  }
  for (const [identity, pinned] of pinnedPackages) {
    errors.push(`pins.swiftPackages lists ${identity} ${pinned}, which K9.app no longer resolves; remove its entry`);
  }
  const pinnedArtifacts = new Map(Object.entries(manifest.pins.swiftArtifacts));
  for (const artifact of state.object.artifacts) {
    const pinned = pinnedArtifacts.get(artifact.targetName);
    pinnedArtifacts.delete(artifact.targetName);
    if (pinned === undefined) {
      errors.push(`binary target ${artifact.targetName} (${artifact.source.url ?? "local"}) is not described in third-party/notices.json; add it and its statically linked libraries`);
    } else if (pinned !== artifact.source.url) {
      errors.push(`binary target ${artifact.targetName} comes from ${artifact.source.url}, but third-party/notices.json describes ${pinned}; update the components built into it and pins.swiftArtifacts`);
    }
  }
  for (const [target, pinned] of pinnedArtifacts) {
    errors.push(`pins.swiftArtifacts lists ${target} (${pinned}), which K9.app no longer resolves; remove its entry`);
  }
}

function packageRoot(path: string): string | undefined {
  const marker = `${sep}node_modules${sep}`;
  const index = path.lastIndexOf(marker);
  if (index < 0) return undefined;
  const rest = path.slice(index + marker.length).split(sep);
  const depth = rest[0]?.startsWith("@") ? 2 : 1;
  if (rest.length <= depth) return undefined;
  return path.slice(0, index + marker.length) + rest.slice(0, depth).join(sep);
}

async function bundledPackageDirectories(): Promise<string[]> {
  process.chdir(repoRoot);
  const result = await Bun.build({ ...k9BundleOptions(version), metafile: true, throw: false });
  if (!result.success || !result.metafile) {
    for (const log of result.logs) console.error(log);
    fail("could not bundle src/cli.ts to find the packages the k9 helper includes");
  }
  const roots = new Set<string>();
  for (const input of Object.keys(result.metafile.inputs)) {
    if (input.startsWith("k9-stub:")) continue;
    const path = resolve(repoRoot, input);
    if (!existsSync(path)) {
      errors.push(`bundled module ${input} is not a file, so its origin and license are unknown`);
      continue;
    }
    const root = packageRoot(path);
    if (root) {
      roots.add(root);
    } else if (relative(repoRoot, path).startsWith("..")) {
      errors.push(`bundled module ${path} is outside the repository and node_modules, so its origin and license are unknown`);
    }
  }
  return [...roots];
}

function describeLicense(pkg: Record<string, unknown>): string {
  const license = pkg.license ?? pkg.licenses;
  if (typeof license === "string") return license;
  if (Array.isArray(license)) {
    return license.map((item) => (typeof item === "string" ? item : String((item as { type?: string }).type))).join(" OR ");
  }
  if (license && typeof license === "object" && "type" in license) return String(license.type);
  return "not declared in package.json";
}

function repositoryUrl(pkg: Record<string, unknown>): string | undefined {
  const repository = pkg.repository;
  const raw = typeof repository === "string" ? repository : (repository as { url?: string } | undefined)?.url;
  if (!raw) return undefined;
  let url = raw.replace(/^git\+/, "").replace(/\.git$/, "").replace(/^git:\/\//, "https://");
  url = url.replace(/^git@github\.com:/, "https://github.com/").replace(/^ssh:\/\/git@github\.com\//, "https://github.com/");
  if (/^github:/.test(url)) url = `https://github.com/${url.slice("github:".length)}`;
  if (/^[\w.-]+\/[\w.-]+$/.test(url)) url = `https://github.com/${url}`;
  const directory = (repository as { directory?: string } | undefined)?.directory;
  if (directory && url.startsWith("https://github.com/")) url = `${url}/tree/HEAD/${directory}`;
  return url;
}

function packageTexts(root: string, pattern: RegExp): LicenseText[] {
  const texts: LicenseText[] = [];
  const collect = (path: string, label: string) => {
    const stat = statSync(path);
    if (stat.isDirectory()) {
      for (const child of readdirSync(path).sort()) collect(join(path, child), `${label}/${child}`);
    } else if (stat.isFile()) {
      const text = readFileSync(path, "utf8").trim();
      if (text) texts.push({ label, text });
    }
  };
  for (const name of readdirSync(root).sort()) {
    if (pattern.test(name)) collect(join(root, name), name);
  }
  return texts;
}

function npmEntries(roots: string[]): Entry[] {
  const overrides = new Map(Object.entries(manifest.npm));
  const usedOverrides = new Set<string>();
  const entries: Entry[] = [];
  for (const root of roots) {
    const pkgPath = join(root, "package.json");
    if (!existsSync(pkgPath)) {
      errors.push(`${root} has no package.json`);
      continue;
    }
    const pkg = JSON.parse(readFileSync(pkgPath, "utf8")) as Record<string, unknown>;
    const name = String(pkg.name);
    const pkgVersion = String(pkg.version);
    const notes: string[] = [];
    let texts = packageTexts(root, LICENSE_FILE);
    const override = overrides.get(name);
    if (override && texts.length > 0) {
      warnings.push(`${name}@${pkgVersion} now ships its own license file; remove its entry from "npm" in third-party/notices.json`);
    } else if (override) {
      usedOverrides.add(name);
      texts = override.files.map((file) => readLicense(file, `${name}@${pkgVersion}`)).filter((text): text is LicenseText => text !== undefined);
      notes.push(`The npm package ships no license file. The text below is the project's license from ${override.source}.`);
    }
    if (texts.length === 0) {
      errors.push(
        `${name}@${pkgVersion} (${root}) is bundled into the k9 helper but ships no license file; ` +
          `add its upstream license text under third-party/licenses/ and an entry for it in "npm" in third-party/notices.json`,
      );
      continue;
    }
    const repository = repositoryUrl(pkg);
    if (repository) notes.unshift(`Repository: ${repository}`);
    entries.push({
      name,
      version: pkgVersion,
      source: `https://www.npmjs.com/package/${name}/v/${pkgVersion}`,
      license: describeLicense(pkg),
      notes,
      texts: [...texts, ...packageTexts(root, NOTICE_FILE)],
    });
  }
  for (const name of overrides.keys()) {
    if (!usedOverrides.has(name) && !entries.some((entry) => entry.name === name)) {
      warnings.push(`"npm" in third-party/notices.json lists ${name}, which the k9 helper no longer bundles; remove its entry`);
    }
  }
  return entries.sort((a, b) => a.name.localeCompare(b.name) || Bun.semver.order(a.version, b.version));
}

function nativeEntries(section: Section): Entry[] {
  return section.components.map((component) => ({
    name: component.name,
    version: component.version,
    source: component.source,
    license: component.license,
    notes: (component.notes ?? []).map(expand),
    texts: component.files
      .map((file) => readLicense(file, component.name))
      .filter((text): text is LicenseText => text !== undefined),
  }));
}

function expand(text: string): string {
  return text.replaceAll("{version}", version);
}

function checkUnusedLicenseFiles() {
  const walk = (directory: string): string[] =>
    readdirSync(directory).flatMap((name) => {
      const path = join(directory, name);
      return statSync(path).isDirectory() ? walk(path) : [relative(LICENSES, path).split(sep).join("/")];
    });
  for (const file of walk(LICENSES)) {
    if (!usedLicenseFiles.has(file)) {
      warnings.push(`third-party/licenses/${file} is not referenced by third-party/notices.json`);
    }
  }
}

function render(parts: { title: string; intro: string[]; entries: Entry[] }[], k9License: string): string {
  const lines: string[] = [];
  const printed = new Map<string, string>();
  const heading = (text: string) => lines.push(RULE, text, RULE, "");

  lines.push(
    `K9 ${version} THIRD-PARTY NOTICES`,
    "",
    "K9 is released under the MIT License (below). Source code:",
    REPOSITORY,
    "",
    "K9 includes the third-party software listed in this file. Each component is",
    "listed with its version, where it comes from and its license, followed by the",
    "full license texts. This file is generated when K9 is built",
    "(scripts/third-party-notices.ts and third-party/notices.json).",
    "",
    "CONTENTS",
    "",
  );
  parts.forEach((part, index) => {
    lines.push(`Part ${index + 1}. ${part.title}`);
    for (const entry of part.entries) lines.push(`  - ${entry.name} ${entry.version} (${entry.license})`);
    lines.push("");
  });

  heading(`K9 ${version}`);
  lines.push(k9License, "");

  parts.forEach((part, index) => {
    heading(`Part ${index + 1}. ${part.title}`);
    for (const paragraph of part.intro) lines.push(paragraph, "");
    for (const entry of part.entries) {
      lines.push(RULE, `${entry.name} ${entry.version}`, "-".repeat(80));
      if (entry.source) lines.push(`Source:  ${entry.source}`);
      lines.push(`License: ${entry.license}`, "");
      for (const note of entry.notes) lines.push(note, "");
      for (const text of entry.texts) {
        const key = text.text.replace(/\s+/g, " ");
        const first = printed.get(key);
        lines.push(`--- ${text.label} ---`, "");
        if (first) {
          lines.push(`Same text as ${first} above.`, "");
        } else {
          printed.set(key, `${text.label} of ${entry.name} ${entry.version}`);
          lines.push(text.text, "");
        }
      }
    }
  });
  return `${lines.join("\n").trimEnd()}\n`;
}

checkBun();
if (values["swift-packages"]) {
  checkSwiftPackages(values["swift-packages"]);
} else {
  warnings.push("--swift-packages was not given, so the resolved Swift packages were not checked against third-party/notices.json");
}

const k9LicensePath = join(repoRoot, "LICENSE");
if (!existsSync(k9LicensePath)) fail("LICENSE is missing at the repository root");
const k9License = readFileSync(k9LicensePath, "utf8").trim();

const [appSection, helperSection, ...otherSections] = manifest.sections;
if (!appSection || !helperSection) fail("third-party/notices.json must start with the K9.app and k9 helper sections");
const npm = npmEntries(await bundledPackageDirectories());
const parts = [
  { title: appSection.title, intro: (appSection.intro ?? []).map(expand), entries: nativeEntries(appSection) },
  { title: helperSection.title, intro: (helperSection.intro ?? []).map(expand), entries: nativeEntries(helperSection) },
  {
    title: "npm packages bundled into the k9 helper",
    intro: [
      "The k9 helper bundles K9's TypeScript sources with the npm packages below, as resolved from bun.lock. The list is taken from the module graph of the helper build itself.",
    ],
    entries: npm,
  },
  ...otherSections.map((section) => ({ title: section.title, intro: (section.intro ?? []).map(expand), entries: nativeEntries(section) })),
];
checkUnusedLicenseFiles();

for (const warning of warnings) console.error(`warning: ${warning}`);
if (errors.length > 0) {
  for (const error of errors) console.error(`error: ${error}`);
  fail(`third-party notices are incomplete (${errors.length} problem${errors.length === 1 ? "" : "s"})`);
}

const output = render(parts, k9License);
mkdirSync(dirname(outfile), { recursive: true });
writeFileSync(outfile, output);
const nativeCount = parts.reduce((count, part) => count + (part.entries === npm ? 0 : part.entries.length), 0);
console.log(
  `wrote ${outfile}: ${nativeCount} native components, ${npm.length} npm packages, ${Math.round(output.length / 1024)} KB`,
);
