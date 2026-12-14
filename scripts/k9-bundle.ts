import { resolve } from "node:path";
import type { BunPlugin } from "bun";

export const repoRoot = resolve(import.meta.dir, "..");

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

export function k9BundleOptions(version: string): {
  entrypoints: string[];
  target: "bun";
  format: "esm";
  minify: boolean;
  define: Record<string, string>;
  plugins: BunPlugin[];
} {
  return {
    entrypoints: ["./src/cli.ts"],
    target: "bun",
    format: "esm",
    minify: true,
    define: {
      "process.env.NODE_ENV": JSON.stringify("production"),
      K9_BUILD_VERSION: JSON.stringify(version),
    },
    plugins: [stubReactDevtools],
  };
}
