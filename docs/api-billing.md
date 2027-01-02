# API provider billing

Provider channels, their `type`, `model`, `auth`, `api_key_env`, and `base_url`, the fallback order, and notifications are configured as described in [Configuration](configuration.md).

K9 meters every call it makes through an API channel (`[dispatcher.providers.<name>]`) and can cap each channel's monthly spend. Edit the fields in K9.app under Settings > API Providers, or in `config.toml`:

```toml
[dispatcher.providers.claude]
type = "anthropic"
model = "claude-opus-5-5"
api_key_env = "ANTHROPIC_API_KEY"
monthly_budget_usd = 50

[dispatcher.providers.relay]
type = "openai"
model = "relay-large"
api_key_env = "RELAY_API_KEY"
base_url = "https://llm.example.com/v1"
monthly_budget_usd = 20
input_usd_per_mtok = 0.8
output_usd_per_mtok = 3.2
cache_read_usd_per_mtok = 0.08
```

- **Keys**: all optional, and only for API-key channels. `monthly_budget_usd` is greater than 0. `input_usd_per_mtok`, `output_usd_per_mtok`, `cache_read_usd_per_mtok`, and `cache_write_usd_per_mtok` are USD per million tokens, 0 or more.
- **Cost**: each call is priced from the built-in pi-ai price list for the channel's `type`, matched by its exact `model` id. Each price key you set overrides that field only. Cache prices fall back to the list price, or 0 when the model is not listed. A model that is not listed records tokens without a cost unless both `input_usd_per_mtok` and `output_usd_per_mtok` are set, and calls without a cost do not count toward the budget.
- **Budget**: spend counts per calendar month in the server's local time. K9 logs a warning, plus a macOS notification when notifications are on, at 80% and at 100% of the budget, once each per month. Changing the budget re-arms them.
- **Exhausted channels**: a channel at or over its budget is skipped. Dispatcher calls use the next channel in the fallback order, and the K9 Agent picks the next usable channel at its next launch. Raising or removing the budget makes the channel usable again.
- **Estimates**: spend comes from K9's own ledger, not from the provider, and can differ from the provider's invoice. Set price overrides for OpenAI-compatible endpoints and other channels whose prices differ from the list.
- **Subscription channels**: a channel with `auth = "subscription"` (Sign in with ChatGPT) draws on your ChatGPT plan and is not billed per token. K9 records its tokens at $0 with the price source `subscription`, so its calls never count as unpriced. The app shows Subscription instead of a price or spend for the channel's row in Settings > API Providers and for each of its calls in the task Inspector. It also shows Subscription for these totals when all their calls went through subscription channels: the Today, This Month, and All Time tiles and the This Month by Purpose rows in Settings > API Providers, a task's API Usage card, and a K9 Agent session header. One of these totals that also has other calls shows their spend, and the tooltips of the tiles, the API Usage card, and the session header count the subscription calls. It has no budget and no price keys, and it is never skipped for spend.
- **Comments**: translating comments and summarizing a task's discussion in the Comments page and the inspector go through the dispatcher like other calls, with the purposes `comment_translation` and `comment_summary`. Results are cached per comment, or per task and new comment, and per language, so reopening a thread costs nothing.
- **Agent memory**: each batch that learns or audits notes is one agent run on the channel the K9 Agent uses, with the purpose `memory`. Agent memory is on by default; Settings > General or `[memory] enabled = false` turns it off. K9 starts no batch, and stops a running one unless only its final answer is left, once these calls have cost the daily limit: $3, or what you set in Settings > General or as `[memory] daily_limit_usd`. A batch that was stopped starts over the next day, or as soon as you raise the limit, and what it has cost so far is lost, so with a limit below the cost of one batch K9 may learn nothing. To keep a low limit from always stopping the same work, each day starts with another project, and in every other round with its audit. For this limit, a call without a price or on a subscription channel counts as $0.10. On a channel with a monthly budget, K9 also starts no batch while this month's spend, all calls included, is above 80% of the budget's share for the days so far, so that learning does not use up what screening, triage and the K9 Agent need. Settings, Runtime & Logs and `k9 memory list` say so while the limit or the budget holds learning back.
- **Connection tests**: Test Connection in the Setup Guide sends one small request through a single channel, without fallback and after the same readiness and budget checks, and records it with the purpose `connection_test`.
- **Ledger**: one row per model call in the `api_usage` table, kept with the tasks in `~/.k9/store.db` or on [your hub](hub.md). Calls whose response K9 rejects are still recorded; requests that fail before a billed response are not. Renaming a channel in Settings moves its history; a removed channel keeps it.
- **Where to see it**: Settings > API Providers, each K9 Agent session header, and the task Inspector.
