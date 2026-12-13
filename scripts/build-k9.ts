import { mkdirSync, rmSync } from "node:fs";
import { dirname, resolve } from "node:path";
import { parseArgs } from "node:util";
import type { BunPlugin } from "bun";

const MINIMUM_BUN_VERSION = "1.4.1";

function fail(message: string): never {
  console.error(message);
  process.exit(1);
}

const { values } = parseArgs({
  args: process.argv.slice(2),
  options: {
    outfile: { type: "string" },
    version: { type: "string" },
  },
  strict: true,
});

if (!values.outfile || !values.version) {
  fail("Usage: bun scripts/build-k9.ts --outfile <path> --version <X.Y.Z>");
}
if (!/^\d+\.\d+\.\d+$/.test(values.version)) {
  fail(`--version must look like X.Y.Z, got "${values.version}"`);
}
if (Bun.semver.order(Bun.version, MINIMUM_BUN_VERSION) < 0) {
  fail(`Bun ${MINIMUM_BUN_VERSION} or newer is required to compile a correctly signed k9, found ${Bun.version}`);
}

const outfile = resolve(values.outfile);
const repoRoot = resolve(import.meta.dir, "..");
process.chdir(repoRoot);
mkdirSync(dirname(outfile), { recursive: true });

const stubReactDevtools: BunPlugin = {
  name: "stub-react-devtools-core",
  setup(build) {
    build.onResolve({ filter: /^react-devtools-core$/ }, () => ({
      path: "react-devtools-core",
      namespace: "k9-stub",
    }));
    build.onLoad({ filter: /.*/, namespace: "k9-stub" }, () => ({
      contents: "export default { connectToDevTools() {} };",
      loader: "js",
    }));
  },
};

const result = await Bun.build({
  entrypoints: ["./src/cli.ts"],
  format: "esm",
  minify: true,
  bytecode: true,
  sourcemap: "linked",
  compile: {
    target: "bun-darwin-arm64",
    outfile,
    autoloadDotenv: false,
    autoloadBunfig: false,
  },
  define: {
    "process.env.NODE_ENV": JSON.stringify("production"),
    K9_BUILD_VERSION: JSON.stringify(values.version),
  },
  plugins: [stubReactDevtools],
  throw: false,
});

if (!result.success) {
  for (const log of result.logs) {
    console.error(log);
  }
  fail(`Failed to compile k9 ${values.version}`);
}

for (const output of result.outputs) {
  if (output.kind === "sourcemap") {
    rmSync(output.path, { force: true });
  }
}

console.log(`Built k9 ${values.version} at ${outfile}`);
