import { createModels } from "@earendil-works/pi-ai";
import { registerBunOAuthFlows } from "@earendil-works/pi-ai/bun-oauth";
import { anthropicProvider } from "@earendil-works/pi-ai/providers/anthropic";
import { googleProvider } from "@earendil-works/pi-ai/providers/google";
import { openaiProvider } from "@earendil-works/pi-ai/providers/openai";
import { credentialStore } from "./credentials";

registerBunOAuthFlows();

export const models = createModels({
  credentials: credentialStore,
  authContext: {
    env: async () => undefined,
    fileExists: async () => false,
  },
  identity: { attribution: null },
});
models.setProvider(anthropicProvider());
models.setProvider(googleProvider());
models.setProvider(openaiProvider());
