import type { StreamFn } from "@earendil-works/pi-agent-core";
import type { Api, AssistantMessage, Model, ThinkingLevel } from "@earendil-works/pi-ai";
import { loadConfig } from "./config";
import { DEMO_MODE, demoUnavailableMessage } from "./demo";
import { getProviderOrder } from "./dispatcher";
import { models } from "./pi-models";
import { channelApiKey, channelReadiness, channelSubscription, type SubscriptionDef } from "./subscriptions";
import type { K9Config, ProviderConfig, ProviderType } from "./types";
import { budgetBlockReason, recordApiUsage, tokenUsageFromPi, type UsageContext } from "./usage";

const PI_PROVIDER_IDS: Partial<Record<ProviderType, string>> = {
  anthropic: "anthropic",
  gemini: "google",
};

export interface AgentModelChoice {
  name: string;
  provider: ProviderConfig;
  model: Model<Api>;
  apiKey: string | undefined;
  thinkingLevel: ThinkingLevel;
}

function agentProviderId(provider: ProviderConfig): string | null {
  if (provider.auth === "subscription") {
    return channelSubscription(provider)?.pi_provider ?? null;
  }
  return PI_PROVIDER_IDS[provider.type] ?? null;
}

function piBaseUrl(provider: ProviderConfig): string | undefined {
  const raw = provider.base_url?.trim().replace(/\/+$/, "");
  if (!raw) return undefined;
  return provider.type === "anthropic" ? raw.replace(/\/v1\/messages$/, "") : raw;
}

function catalogModel(providerId: string, provider: ProviderConfig, subscription: SubscriptionDef | null): Model<Api> | null {
  const known = models.getModel(providerId, provider.model);
  if (subscription) {
    return known ? { ...known } : null;
  }
  const template = known ?? models.getModels(providerId)[0];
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
    return Boolean(agentProviderId(provider) && channelReadiness(provider).ready);
  });
  return usable.length > 0 && usable.every((name) => budgetBlockReason(config, name) !== null);
}

export function agentProviderLabel(config: K9Config): string | null {
  try {
    const choice = resolveAgentModel(config);
    return `${choice.name} · ${choice.model.id}`;
  } catch {
    return null;
  }
}

interface AgentModelScan {
  choice: AgentModelChoice | null;
  skipped: string[];
  problems: string[];
}

export function agentModelProblem(config: K9Config): string | null {
  try {
    const scan = scanAgentModels(config);
    return scan.choice || scan.problems.length === 0 ? null : scan.problems.join("; ");
  } catch {
    return null;
  }
}

export function resolveAgentModel(config: K9Config): AgentModelChoice {
  const scan = scanAgentModels(config);
  if (scan.choice) {
    return scan.choice;
  }
  throw new Error(missingModelMessage(scan));
}

export function agentModelMissing(config: K9Config): string | null {
  const scan = scanAgentModels(config);
  return scan.choice ? null : missingModelMessage(scan);
}

function missingModelMessage(scan: AgentModelScan): string {
  return `The K9 agent needs an Anthropic or Gemini API key or a ChatGPT sign-in (${scan.skipped.join(" | ") || "none configured"})`;
}

function scanAgentModels(config: K9Config): AgentModelScan {
  const skipped: string[] = [];
  const problems: string[] = [];
  for (const name of getProviderOrder(config)) {
    const provider = config.dispatcher.providers[name];
    const readiness = channelReadiness(provider);
    const providerId = agentProviderId(provider);
    if (!providerId) {
      skipped.push(
        provider.auth === "subscription" ? `${name}: ${readiness.reason}` : `${name}: ${provider.type} cannot drive the K9 agent`
      );
      continue;
    }
    if (!readiness.ready) {
      skipped.push(`${name}: ${readiness.reason}`);
      continue;
    }
    const subscription = channelSubscription(provider);
    const apiKey = subscription ? undefined : channelApiKey(provider);
    if (apiKey === null) {
      skipped.push(`${name}: missing secret ${provider.api_key_env}`);
      continue;
    }
    const blocked = budgetBlockReason(config, name);
    if (blocked) {
      skipped.push(`${name}: ${blocked}`);
      continue;
    }
    if (provider.base_url !== undefined && typeof provider.base_url !== "string") {
      const reason = `${name}: base_url in config.toml must be text in quotes`;
      skipped.push(reason);
      problems.push(reason);
      continue;
    }
    const model = catalogModel(providerId, provider, subscription);
    if (!model) {
      const reason = subscription
        ? `${name}: model ${provider.model} is not available with Sign in with ${subscription.label}`
        : `${name}: no ${providerId} models available`;
      skipped.push(reason);
      problems.push(reason);
      continue;
    }
    return { choice: { name, provider, model, apiKey, thinkingLevel: config.dispatcher.effort }, skipped, problems };
  }
  return { choice: null, skipped, problems };
}

function recordAgentUsage(
  config: K9Config,
  name: string,
  provider: ProviderConfig,
  context: UsageContext,
  message: AssistantMessage
): void {
  recordApiUsage(
    config,
    name,
    provider,
    tokenUsageFromPi(message.usage),
    context,
    message.stopReason !== "error" && message.stopReason !== "aborted"
  );
}

export function currentConfig(fallback: K9Config): K9Config {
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
    const provider = { ...current, type: choice.provider.type, auth: choice.provider.auth, model: choice.provider.model };
    const stream = models.streamSimple(model, transcript, options);
    stream
      .result()
      .then((message) => recordAgentUsage(config, choice.name, provider, context, message))
      .catch(() => undefined);
    return stream;
  };
}
