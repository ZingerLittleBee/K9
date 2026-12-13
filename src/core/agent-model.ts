import type { StreamFn } from "@earendil-works/pi-agent-core";
import { createModels, type Api, type AssistantMessage, type Model, type ThinkingLevel } from "@earendil-works/pi-ai";
import { anthropicProvider } from "@earendil-works/pi-ai/providers/anthropic";
import { googleProvider } from "@earendil-works/pi-ai/providers/google";
import { loadConfig, resolveSecret } from "./config";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { getProviderOrder } from "./dispatcher";
import type { K9Config, ProviderConfig, ProviderType } from "./types";
import { budgetBlockReason, recordApiUsage, type UsageContext } from "./usage";

const PI_PROVIDER_IDS: Partial<Record<ProviderType, string>> = {
  anthropic: "anthropic",
  gemini: "google",
};

const agentModels = createModels({ identity: { attribution: null } });
agentModels.setProvider(anthropicProvider());
agentModels.setProvider(googleProvider());

export interface AgentModelChoice {
  name: string;
  provider: ProviderConfig;
  model: Model<Api>;
  apiKey: string;
  thinkingLevel: ThinkingLevel;
}

function agentProviderNames(config: K9Config): string[] {
  return getProviderOrder(config).filter(
    (name) => PI_PROVIDER_IDS[config.dispatcher.providers[name].type] && !budgetBlockReason(config, name)
  );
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

export function agentBudgetBlocked(config: K9Config): boolean {
  const usable = getProviderOrder(config).filter((name) => {
    const provider = config.dispatcher.providers[name];
    return Boolean(PI_PROVIDER_IDS[provider.type] && resolveSecret(provider.api_key_env));
  });
  return usable.length > 0 && usable.every((name) => budgetBlockReason(config, name) !== null);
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
    const blocked = budgetBlockReason(config, name);
    if (blocked) {
      skipped.push(`${name}: ${blocked}`);
      continue;
    }
    const model = catalogModel(providerId, provider);
    if (!model) {
      skipped.push(`${name}: no ${providerId} models available`);
      continue;
    }
    return { name, provider, model, apiKey, thinkingLevel: config.dispatcher.effort };
  }
  throw new Error(
    `The K9 agent needs an Anthropic or Gemini provider in the API channel (${skipped.join(" | ") || "none configured"})`
  );
}

function recordAgentUsage(
  config: K9Config,
  name: string,
  provider: ProviderConfig,
  context: UsageContext,
  message: AssistantMessage
): void {
  const usage = message.usage;
  recordApiUsage(
    config,
    name,
    provider,
    {
      input: usage.input,
      output: usage.output,
      cacheRead: usage.cacheRead,
      cacheWrite: usage.cacheWrite,
      cacheWrite1h: usage.cacheWrite1h,
      reasoning: usage.reasoning,
    },
    context,
    message.stopReason !== "error" && message.stopReason !== "aborted"
  );
}

function currentConfig(fallback: K9Config): K9Config {
  try {
    return loadConfig();
  } catch {
    return fallback;
  }
}

export function meteredAgentStream(launchConfig: K9Config, choice: AgentModelChoice, context: UsageContext): StreamFn {
  return async (model, transcript, options) => {
    if (DEMO_MODE) {
      throw new Error(demoUnavailableMessage("model calls"));
    }
    const config = currentConfig(launchConfig);
    const current = config.dispatcher.providers[choice.name];
    if (!current) {
      throw new Error(`${choice.name} is no longer an API provider. Send the message again to use the current providers`);
    }
    const blocked = budgetBlockReason(config, choice.name);
    if (blocked) {
      throw new Error(`${choice.name}: ${blocked}`);
    }
    const provider = { ...current, type: choice.provider.type, model: choice.provider.model };
    const stream = agentModels.streamSimple(model, transcript, options);
    stream
      .result()
      .then((message) => recordAgentUsage(config, choice.name, provider, context, message))
      .catch(() => undefined);
    return stream;
  };
}

export function resolveAgentProviderLabel(config: K9Config): string | null {
  try {
    const choice = resolveAgentModel(config);
    return `${choice.name} · ${choice.model.id}`;
  } catch {
    return null;
  }
}
