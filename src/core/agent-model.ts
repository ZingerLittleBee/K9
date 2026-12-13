import { createModels, type Api, type Model, type ThinkingLevel } from "@earendil-works/pi-ai";
import { anthropicProvider } from "@earendil-works/pi-ai/providers/anthropic";
import { googleProvider } from "@earendil-works/pi-ai/providers/google";
import { resolveSecret } from "./config";
import { getProviderOrder } from "./dispatcher";
import type { K9Config, ProviderConfig, ProviderType } from "./types";

const PI_PROVIDER_IDS: Partial<Record<ProviderType, string>> = {
  anthropic: "anthropic",
  gemini: "google",
};

export const agentModels = createModels({ identity: { attribution: null } });
agentModels.setProvider(anthropicProvider());
agentModels.setProvider(googleProvider());

export interface AgentModelChoice {
  name: string;
  model: Model<Api>;
  apiKey: string;
  thinkingLevel: ThinkingLevel;
}

function agentProviderNames(config: K9Config): string[] {
  return getProviderOrder(config).filter((name) => PI_PROVIDER_IDS[config.dispatcher.providers[name].type]);
}

function piBaseUrl(provider: ProviderConfig): string | undefined {
  const raw = provider.base_url?.trim().replace(/\/+$/, "");
  if (!raw) return undefined;
  return provider.type === "anthropic" ? raw.replace(/\/v1\/messages$/, "") : raw;
}

function catalogModel(providerId: string, provider: ProviderConfig): Model<Api> | null {
  const known = agentModels.getModel(providerId, provider.model);
  const template = known ?? agentModels.getModels(providerId)[0];
  if (!template) return null;
  const model: Model<Api> = known ? { ...known } : { ...template, id: provider.model, name: provider.model };
  const baseUrl = piBaseUrl(provider);
  if (baseUrl) {
    model.baseUrl = baseUrl;
  }
  return model;
}

export function agentProviderLabel(config: K9Config): string | null {
  const name = agentProviderNames(config)[0];
  return name ? `${name} · ${config.dispatcher.providers[name].model}` : null;
}

export function resolveAgentModel(config: K9Config): AgentModelChoice {
  const skipped: string[] = [];
  for (const name of getProviderOrder(config)) {
    const provider = config.dispatcher.providers[name];
    const providerId = PI_PROVIDER_IDS[provider.type];
    if (!providerId) {
      skipped.push(`${name}: ${provider.type} cannot drive the K9 agent`);
      continue;
    }
    const apiKey = resolveSecret(provider.api_key_env);
    if (!apiKey) {
      skipped.push(`${name}: missing secret ${provider.api_key_env}`);
      continue;
    }
    const model = catalogModel(providerId, provider);
    if (!model) {
      skipped.push(`${name}: no ${providerId} models available`);
      continue;
    }
    return { name, model, apiKey, thinkingLevel: config.dispatcher.effort };
  }
  throw new Error(
    `The K9 agent needs an Anthropic or Gemini provider in the API channel (${skipped.join(" | ") || "none configured"})`
  );
}

export function resolveAgentProviderLabel(config: K9Config): string | null {
  try {
    const choice = resolveAgentModel(config);
    return `${choice.name} · ${choice.model.id}`;
  } catch {
    return null;
  }
}
