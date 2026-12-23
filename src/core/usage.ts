import { calculateCost, createModels, type Api, type Model, type Usage } from "@earendil-works/pi-ai";
import { anthropicProvider } from "@earendil-works/pi-ai/providers/anthropic";
import { googleProvider } from "@earendil-works/pi-ai/providers/google";
import { openaiProvider } from "@earendil-works/pi-ai/providers/openai";
import type { K9Database } from "./db";
import { notifyMacOS } from "./notify";
import type {
  ApiChannelPricing,
  ApiPriceRates,
  ApiPriceSource,
  ApiUsageChannelReport,
  ApiUsagePurpose,
  ApiUsageReport,
  ApiUsageTotals,
  K9Config,
  ProviderConfig,
  ProviderType,
  TaskApiUsage,
} from "./types";

export interface TokenUsage {
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
  cacheWrite1h?: number;
  reasoning?: number;
}

export interface UsageContext {
  purpose: ApiUsagePurpose;
  projectId?: string | null;
  taskId?: string | null;
  sessionId?: string | null;
}

type UsageLog = (message: string) => void;

const CATALOG_PROVIDER_IDS: Record<ProviderType, string> = {
  anthropic: "anthropic",
  gemini: "google",
  openai: "openai",
};

const BUDGET_ALERT_LEVELS = [1, 0.8];
const UNPRICED_MEMORY_CALL_USD = 0.1;
const REPORT_DAYS = 30;

const priceCatalog = createModels({ identity: { attribution: null } });
priceCatalog.setProvider(anthropicProvider());
priceCatalog.setProvider(googleProvider());
priceCatalog.setProvider(openaiProvider());

let ledger: { db: K9Database; log: UsageLog } | null = null;

export function bindUsageLedger(db: K9Database | null, log: UsageLog = () => {}): void {
  ledger = db ? { db, log } : null;
}

export function emptyApiUsageTotals(): ApiUsageTotals {
  return {
    cost_usd: 0,
    calls: 0,
    unpriced_calls: 0,
    subscription_calls: 0,
    input_tokens: 0,
    output_tokens: 0,
    cache_read_tokens: 0,
    cache_write_tokens: 0,
  };
}

export function formatUsd(value: number): string {
  return Math.abs(value) >= 1 || value === 0 ? `$${value.toFixed(2)}` : `$${value.toFixed(4)}`;
}

export function dayStart(now = new Date()): Date {
  return new Date(now.getFullYear(), now.getMonth(), now.getDate());
}

export function monthStart(now = new Date()): Date {
  return new Date(now.getFullYear(), now.getMonth(), 1);
}

function monthKey(now: Date): string {
  return `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, "0")}`;
}

function rateValue(value: unknown): number | null {
  return typeof value === "number" && Number.isFinite(value) && value >= 0 ? value : null;
}

function isSubscriptionChannel(provider: ProviderConfig | undefined): boolean {
  return provider?.auth === "subscription";
}

export function tokenUsageFromPi(usage: Usage): TokenUsage {
  return {
    input: usage.input,
    output: usage.output,
    cacheRead: usage.cacheRead,
    cacheWrite: usage.cacheWrite,
    cacheWrite1h: usage.cacheWrite1h,
    reasoning: usage.reasoning,
  };
}

export function monthlyBudget(provider: ProviderConfig | undefined): number | null {
  if (isSubscriptionChannel(provider)) return null;
  const value = provider?.monthly_budget_usd;
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? value : null;
}

function catalogModel(provider: ProviderConfig): Model<Api> | undefined {
  const providerId = CATALOG_PROVIDER_IDS[provider.type];
  if (!providerId || typeof provider.model !== "string" || !provider.model) return undefined;
  return priceCatalog.getModel(providerId, provider.model);
}

function priceOverrides(provider: ProviderConfig): Record<keyof ApiPriceRates, number | null> {
  return {
    input: rateValue(provider.input_usd_per_mtok),
    output: rateValue(provider.output_usd_per_mtok),
    cache_read: rateValue(provider.cache_read_usd_per_mtok),
    cache_write: rateValue(provider.cache_write_usd_per_mtok),
  };
}

export function channelPricing(provider: ProviderConfig): ApiChannelPricing {
  if (isSubscriptionChannel(provider)) {
    return { source: "subscription", rates: null, catalog: null };
  }
  const model = catalogModel(provider);
  const catalog: ApiPriceRates | null = model
    ? {
        input: model.cost.input,
        output: model.cost.output,
        cache_read: model.cost.cacheRead,
        cache_write: model.cost.cacheWrite,
      }
    : null;
  const overrides = priceOverrides(provider);
  const input = overrides.input ?? catalog?.input ?? null;
  const output = overrides.output ?? catalog?.output ?? null;
  if (input === null || output === null) {
    return { source: "unknown", rates: null, catalog };
  }
  const hasOverride = Object.values(overrides).some((value) => value !== null);
  return {
    source: hasOverride ? "custom" : "catalog",
    rates: {
      input,
      output,
      cache_read: overrides.cache_read ?? catalog?.cache_read ?? 0,
      cache_write: overrides.cache_write ?? catalog?.cache_write ?? 0,
    },
    catalog,
  };
}

function wholeTokens(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value) && value > 0 ? Math.round(value) : 0;
}

function normalizeTokens(tokens: TokenUsage): Required<TokenUsage> {
  const cacheWrite = wholeTokens(tokens.cacheWrite);
  return {
    input: wholeTokens(tokens.input),
    output: wholeTokens(tokens.output),
    cacheRead: wholeTokens(tokens.cacheRead),
    cacheWrite,
    cacheWrite1h: Math.min(wholeTokens(tokens.cacheWrite1h), cacheWrite),
    reasoning: wholeTokens(tokens.reasoning),
  };
}

function pricedModel(provider: ProviderConfig, rates: ApiPriceRates): Model<Api> {
  const overrides = priceOverrides(provider);
  const set: Partial<Record<"input" | "output" | "cacheRead" | "cacheWrite", number>> = {};
  if (overrides.input !== null) set.input = overrides.input;
  if (overrides.output !== null) set.output = overrides.output;
  if (overrides.cache_read !== null) set.cacheRead = overrides.cache_read;
  if (overrides.cache_write !== null) set.cacheWrite = overrides.cache_write;
  const model = catalogModel(provider);
  if (model) {
    return {
      ...model,
      cost: {
        ...model.cost,
        ...set,
        tiers: model.cost.tiers?.map((tier) => ({ ...tier, ...set })),
      },
    };
  }
  return {
    cost: { input: rates.input, output: rates.output, cacheRead: rates.cache_read, cacheWrite: rates.cache_write },
  } as Model<Api>;
}

export function usageCost(
  provider: ProviderConfig,
  tokens: TokenUsage
): { cost_usd: number | null; source: ApiPriceSource } {
  if (isSubscriptionChannel(provider)) {
    return { cost_usd: 0, source: "subscription" };
  }
  const pricing = channelPricing(provider);
  if (!pricing.rates) {
    return { cost_usd: null, source: "unknown" };
  }
  const counts = normalizeTokens(tokens);
  const priced = pricedModel(provider, pricing.rates);
  const usage: Usage = {
    input: counts.input,
    output: counts.output,
    cacheRead: counts.cacheRead,
    cacheWrite: counts.cacheWrite,
    cacheWrite1h: counts.cacheWrite1h,
    totalTokens: counts.input + counts.output + counts.cacheRead + counts.cacheWrite,
    cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 },
  };
  return { cost_usd: calculateCost(priced, usage).total, source: pricing.source };
}

function budgetAlertKey(channel: string): string {
  return `api_budget_alert:${channel}`;
}

export function renameApiUsageChannel(db: K9Database, from: string, to: string): number {
  const moved = db.renameApiUsageProvider(from, to);
  const alert = db.getMeta(budgetAlertKey(from));
  if (alert !== null) {
    db.setMeta(budgetAlertKey(to), alert);
    db.deleteMeta(budgetAlertKey(from));
  }
  return moved;
}

export function budgetBlockReason(config: K9Config, channel: string, now = new Date()): string | null {
  if (!ledger) return null;
  const budget = monthlyBudget(config.dispatcher.providers[channel]);
  if (budget === null) return null;
  const spent = ledger.db.apiUsageCostSince(channel, monthStart(now).toISOString());
  if (spent < budget) return null;
  return `monthly budget of ${formatUsd(budget)} reached (${formatUsd(spent)} spent this month)`;
}

export function aheadOfBudget(config: K9Config, db: K9Database, channel: string, now = new Date()): boolean {
  const budget = monthlyBudget(config.dispatcher.providers[channel]);
  if (budget === null) return false;
  const start = monthStart(now);
  const end = new Date(now.getFullYear(), now.getMonth() + 1, 1);
  const elapsed = (now.getTime() - start.getTime()) / (end.getTime() - start.getTime());
  return db.apiUsageCostSince(channel, start.toISOString()) > budget * Math.min(...BUDGET_ALERT_LEVELS) * elapsed;
}

export function memoryLimitReached(config: K9Config, db: K9Database, now = new Date()): boolean {
  const spent = db.apiUsageTotals("purpose = 'memory' AND created_at >= ?", dayStart(now).toISOString());
  const unpriced = (spent.unpriced_calls + spent.subscription_calls) * UNPRICED_MEMORY_CALL_USD;
  return spent.cost_usd + unpriced >= config.memory.daily_limit_usd;
}

export function recordApiUsage(
  config: K9Config,
  channel: string,
  provider: ProviderConfig,
  tokens: TokenUsage,
  context: UsageContext,
  ok: boolean
): void {
  if (!ledger) return;
  const current = ledger;
  try {
    const counts = normalizeTokens(tokens);
    if (counts.input + counts.output + counts.cacheRead + counts.cacheWrite === 0) return;
    const { cost_usd, source } = usageCost(provider, counts);
    current.db.insertApiUsage({
      created_at: new Date().toISOString(),
      provider: channel,
      provider_type: provider.type,
      model: provider.model,
      purpose: context.purpose,
      project_id: context.projectId ?? null,
      task_id: context.taskId ?? null,
      session_id: context.sessionId ?? null,
      input_tokens: counts.input,
      output_tokens: counts.output,
      cache_read_tokens: counts.cacheRead,
      cache_write_tokens: counts.cacheWrite,
      reasoning_tokens: counts.reasoning,
      cost_usd,
      price_source: source,
      ok,
    });
    checkBudgetAlert(config, channel, current);
  } catch (err) {
    current.log(`Could not record API usage for ${channel}: ${err instanceof Error ? err.message : String(err)}`);
  }
}

function checkBudgetAlert(config: K9Config, channel: string, current: { db: K9Database; log: UsageLog }): void {
  const budget = monthlyBudget(config.dispatcher.providers[channel]);
  if (budget === null) return;
  const now = new Date();
  const spent = current.db.apiUsageCostSince(channel, monthStart(now).toISOString());
  const level = BUDGET_ALERT_LEVELS.find((candidate) => spent >= budget * candidate);
  if (level === undefined) return;
  const key = budgetAlertKey(channel);
  const [previousMonth, previousLevel, previousBudget] = (current.db.getMeta(key) ?? "").split("|");
  if (previousMonth === monthKey(now) && Number(previousBudget) === budget && Number(previousLevel) >= level) {
    return;
  }
  current.db.setMeta(key, `${monthKey(now)}|${level}|${budget}`);
  const text =
    level >= 1
      ? `${channel} reached its monthly API budget: ${formatUsd(spent)} of ${formatUsd(budget)}. K9 skips this provider until next month or until the budget is raised.`
      : `${channel} used ${Math.floor((spent / budget) * 100)}% of its monthly API budget: ${formatUsd(spent)} of ${formatUsd(budget)}.`;
  current.log(text);
  if (config.notifications.macos_popup) {
    notifyMacOS("K9 · API budget", text);
  }
}

function totalsByProvider(rows: Array<ApiUsageTotals & { provider: string }>): Map<string, ApiUsageTotals> {
  return new Map(rows.map(({ provider, ...totals }) => [provider, totals]));
}

export function buildApiUsageReport(db: K9Database, config: K9Config, now = new Date()): ApiUsageReport {
  const todayStart = dayStart(now).toISOString();
  const currentMonthStart = monthStart(now).toISOString();
  const daysStart = new Date(now.getFullYear(), now.getMonth(), now.getDate() - (REPORT_DAYS - 1)).toISOString();
  const today = totalsByProvider(db.apiUsageTotalsByProvider(todayStart));
  const month = totalsByProvider(db.apiUsageTotalsByProvider(currentMonthStart));
  const total = totalsByProvider(db.apiUsageTotalsByProvider(""));
  const configured = Object.keys(config.dispatcher.providers);
  const removed = [...total.keys()].filter((name) => !config.dispatcher.providers[name]);
  const channels: ApiUsageChannelReport[] = [...configured, ...removed].map((name) => {
    const provider = config.dispatcher.providers[name];
    const monthTotals = month.get(name) ?? emptyApiUsageTotals();
    const budget = monthlyBudget(provider);
    return {
      provider: name,
      configured: Boolean(provider),
      today: today.get(name) ?? emptyApiUsageTotals(),
      month: monthTotals,
      total: total.get(name) ?? emptyApiUsageTotals(),
      monthly_budget_usd: budget,
      budget_exhausted: budget !== null && monthTotals.cost_usd >= budget,
      pricing: provider ? channelPricing(provider) : null,
    };
  });
  return {
    generated_at: now.toISOString(),
    today_start: todayStart,
    month_start: currentMonthStart,
    today: db.apiUsageTotals("created_at >= ?", todayStart),
    month: db.apiUsageTotals("created_at >= ?", currentMonthStart),
    total: db.apiUsageTotals("1 = 1"),
    channels,
    days: db.apiUsageDays(daysStart),
    purposes: db.apiUsagePurposes(currentMonthStart),
  };
}

export function taskApiUsage(db: K9Database, taskId: string): TaskApiUsage {
  return {
    task_id: taskId,
    totals: db.apiUsageTotals("task_id = ?", taskId),
    entries: db.listApiUsageForTask(taskId).map((row) => ({
      id: row.id,
      created_at: row.created_at,
      provider: row.provider,
      model: row.model,
      purpose: row.purpose,
      input_tokens: row.input_tokens,
      output_tokens: row.output_tokens,
      cache_read_tokens: row.cache_read_tokens,
      cache_write_tokens: row.cache_write_tokens,
      cost_usd: row.cost_usd,
      price_source: row.price_source,
      ok: row.ok === 1,
    })),
  };
}
