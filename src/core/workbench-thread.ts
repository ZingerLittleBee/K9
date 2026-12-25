import { redactSecrets } from "./secret-guard";
import type {
  WorkbenchMessage,
  WorkbenchPlanState,
  WorkbenchPlanStep,
  WorkbenchQuestion,
  WorkbenchQuestionAnswer,
  WorkbenchQuestionItem,
  WorkbenchQuestionOption,
  WorkbenchQuestionState,
  WorkbenchTaskView,
} from "./types";

export const ASK_TOOL = "ask_maintainer";
export const CLOSE_QUESTION_TOOL = "close_question";
export const PLAN_TOOL = "update_plan";
export const QUIET_TOOLS = new Set([ASK_TOOL, CLOSE_QUESTION_TOOL, PLAN_TOOL]);

const TITLE_MAX = 90;
const NOTE_MAX = 320;
const ITEM_MAX = 180;
const ITEMS_MAX = 8;
const OPTION_MAX = 40;
const OPTIONS_MAX = 4;
const STEP_MAX = 60;
const STEPS_MAX = 12;
const VIEWS: WorkbenchTaskView[] = ["result", "screenshots", "changes", "chat"];
const PLAN_STATES: WorkbenchPlanState[] = ["done", "current", "next", "dropped"];

export interface WorkbenchAnswerInput extends WorkbenchQuestionAnswer {
  question_id: string;
}

export interface WorkbenchViewing {
  task_id: string;
  view: WorkbenchTaskView;
  item?: string;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function line(value: unknown, name: string, max: number): string | undefined {
  if (value === undefined || value === null) return undefined;
  if (typeof value !== "string") {
    throw new Error(`${name} must be text`);
  }
  const text = redactSecrets(value).text.replace(/\s+/g, " ").trim();
  if (text.length > max) {
    throw new Error(`${name} has ${text.length} characters, more than the ${max} its card shows. Shorten it`);
  }
  return text || undefined;
}

function required(value: unknown, name: string, max: number): string {
  const text = line(value, name, max);
  if (!text) {
    throw new Error(`${name} is required`);
  }
  return text;
}

function list(value: unknown, name: string, max: number): Record<string, unknown>[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value)) {
    throw new Error(`${name} must be a list`);
  }
  if (value.length > max) {
    throw new Error(`${name} has ${value.length} entries, more than ${max}. Keep the ones that matter`);
  }
  return value.map((entry) => {
    if (!isRecord(entry)) {
      throw new Error(`Every entry of ${name} must be an object`);
    }
    return entry;
  });
}

export const ASK_SCHEMA = {
  type: "object",
  properties: {
    title: {
      type: "string",
      description: "What you need from the maintainer, one short line (e.g. Merge now, or look at the diff first?)",
    },
    note: {
      type: "string",
      description: "Optional. What they must know to answer: the consequence, the risk and why. One or two short sentences. Do not explain how the card works",
    },
    items: {
      type: "array",
      maxItems: ITEMS_MAX,
      description:
        "Optional. Separate points they can accept or want changed, such as deviations from the design. The card lets them mark each point and write what to change, and says that the others count as accepted",
      items: {
        type: "object",
        properties: {
          text: { type: "string", description: "The point in one plain sentence" },
          view: {
            type: "string",
            enum: VIEWS,
            description:
              "Optional. Where the task shows this point: result (the report), screenshots, changes (the diff) or chat (what the coding agent wrote)",
          },
        },
        required: ["text"],
        additionalProperties: false,
      },
    },
    options: {
      type: "array",
      minItems: 1,
      maxItems: OPTIONS_MAX,
      description: "The answers they can press, each named after what happens next (e.g. Create the PR), in one language with your reply. The points they marked come along with any of them, so do not offer accepting or changing points as an answer",
      items: {
        type: "object",
        properties: {
          label: { type: "string", description: "Button text, a few words" },
          recommended: { type: "boolean", description: "True on the one option you recommend" },
        },
        required: ["label"],
        additionalProperties: false,
      },
    },
    reason: { type: "string", description: "One short sentence on why you recommend that option" },
    task_id: { type: "string", description: "The task the question is about, exactly as tools return its id" },
  },
  required: ["title", "options"],
  additionalProperties: false,
};

export function parseQuestion(input: Record<string, unknown>, id: string, now: string): WorkbenchQuestion {
  const options: WorkbenchQuestionOption[] = [];
  for (const entry of list(input.options, "options", OPTIONS_MAX)) {
    const recommended = entry.recommended === true && !options.some((option) => option.recommended);
    options.push({ label: required(entry.label, "An option label", OPTION_MAX), ...(recommended ? { recommended } : {}) });
  }
  if (options.length === 0) {
    throw new Error("options needs at least one answer they can press");
  }
  const items = list(input.items, "items", ITEMS_MAX).map((entry): WorkbenchQuestionItem => {
    const view = VIEWS.find((candidate) => candidate === entry.view);
    return { text: required(entry.text, "An item", ITEM_MAX), ...(view ? { view } : {}) };
  });
  const note = line(input.note, "note", NOTE_MAX);
  const reason = line(input.reason, "reason", NOTE_MAX);
  const taskId = typeof input.task_id === "string" ? input.task_id.trim() : "";
  return {
    id,
    title: required(input.title, "title", TITLE_MAX),
    ...(note ? { note } : {}),
    items,
    options,
    ...(reason ? { reason } : {}),
    ...(taskId ? { task_id: taskId } : {}),
    state: "open",
    created_at: now,
  };
}

export const PLAN_SCHEMA = {
  type: "object",
  properties: {
    steps: {
      type: "array",
      maxItems: STEPS_MAX,
      description: "Every step of the whole goal in order, also the finished ones. An empty list removes the plan",
      items: {
        type: "object",
        properties: {
          title: { type: "string", description: "What the step delivers, a few words in the maintainer's language" },
          state: { type: "string", enum: PLAN_STATES, description: "done, current, next, or dropped when it is no longer wanted" },
          task_id: { type: "string", description: "The K9 task that carries the step, exactly as tools return its id" },
        },
        required: ["title", "state"],
        additionalProperties: false,
      },
    },
  },
  required: ["steps"],
  additionalProperties: false,
};

export function parsePlan(input: Record<string, unknown>): WorkbenchPlanStep[] {
  return list(input.steps, "steps", STEPS_MAX).map((entry) => {
    const state = PLAN_STATES.find((candidate) => candidate === entry.state);
    if (!state) {
      throw new Error(`A step's state must be one of ${PLAN_STATES.join(", ")}`);
    }
    const taskId = typeof entry.task_id === "string" ? entry.task_id.trim() : "";
    return { title: required(entry.title, "A step title", STEP_MAX), state, ...(taskId ? { task_id: taskId } : {}) };
  });
}

export function openQuestions(messages: WorkbenchMessage[]): WorkbenchQuestion[] {
  return messages.flatMap((message) => (message.question?.state === "open" ? [message.question] : []));
}

export function closeQuestions(
  messages: WorkbenchMessage[],
  state: Exclude<WorkbenchQuestionState, "open">,
  matches: (question: WorkbenchQuestion) => boolean
): number {
  const resolvedAt = new Date().toISOString();
  let closed = 0;
  for (const message of messages) {
    if (message.question?.state !== "open" || !matches(message.question)) continue;
    message.question = { ...message.question, state, resolved_at: resolvedAt };
    closed += 1;
  }
  return closed;
}

export function answerQuestion(messages: WorkbenchMessage[], input: WorkbenchAnswerInput): string {
  const message = messages.find((entry) => entry.question?.id === input.question_id);
  const question = message?.question;
  if (!message || !question) {
    throw new Error("This question is no longer in the conversation");
  }
  if (question.state === "superseded" || question.state === "closed") {
    throw new Error("This question no longer needs an answer");
  }
  const option = question.options[input.option];
  if (!option) {
    throw new Error("Choose one of the answers on the card");
  }
  const changes = input.changes.filter((change) => question.items[change.item]);
  const again = question.state === "answered";
  message.question = {
    ...question,
    state: "answered",
    answer: { option: input.option, changes },
    resolved_at: new Date().toISOString(),
  };
  const accepted = question.items.flatMap((_, index) => (changes.some((change) => change.item === index) ? [] : [index + 1]));
  return [
    `[Answer] The maintainer ${again ? "changed their answer to" : "answered"} your question "${question.title}" (${question.id}) on its card with "${option.label}".`,
    ...changes.map(
      ({ item, note }) =>
        `They want point ${item + 1} changed ("${question.items[item].text}"): ${note || "they did not say how, so ask when it is not obvious"}`
    ),
    accepted.length > 0 ? `They accept point ${accepted.join(", ")} as it is.` : "",
  ]
    .filter(Boolean)
    .join("\n");
}

export function typedAnswer(messages: WorkbenchMessage[], message: WorkbenchMessage): string {
  const question = messages.find((entry) => entry.question?.id === message.answers)?.question;
  return (question?.answer?.changes ?? [])
    .map((change) => change.note)
    .filter(Boolean)
    .join("\n");
}

export function describeThread(messages: WorkbenchMessage[], plan: WorkbenchPlanStep[], carriedTasks: string[]): string {
  const open = openQuestions(messages);
  return [
    plan.length > 0 ? `[Plan] ${JSON.stringify(plan)}` : "",
    plan.length === 0 && carriedTasks.length > 1
      ? `[Plan] None yet, although this conversation already carried work on ${carriedTasks.join(", ")}. When they serve one goal, call ${PLAN_TOOL} before you reply, with every step since the conversation began.`
      : "",
    open.length > 0
      ? `[Open questions] ${JSON.stringify(
          open.map(({ id, title, items, options, task_id }) => ({
            id,
            title,
            ...(items.length > 0 ? { items: items.map((item) => item.text) } : {}),
            options: options.map((option) => option.label),
            task_id,
          }))
        )}`
      : "",
  ]
    .filter(Boolean)
    .join("\n");
}

export function describeViewing(viewing: WorkbenchViewing): string {
  const where: Record<WorkbenchTaskView, string> = {
    result: "its report",
    screenshots: "its screenshots",
    changes: "its diff",
    chat: "the coding agent's conversation",
  };
  return `[Viewing] Beside this chat the maintainer has ${viewing.task_id} open on ${where[viewing.view]}${viewing.item ? `: ${JSON.stringify(viewing.item)}` : ""}. "This" and "here" may mean that.`;
}

export function parseAnswer(value: unknown): WorkbenchAnswerInput | null {
  if (!isRecord(value) || typeof value.question_id !== "string" || !Number.isInteger(value.option)) {
    return null;
  }
  const changes = Array.isArray(value.changes) ? value.changes.filter(isRecord) : [];
  return {
    question_id: value.question_id,
    option: Number(value.option),
    changes: changes.flatMap((change) =>
      Number.isInteger(change.item)
        ? [{ item: Number(change.item), note: typeof change.note === "string" ? change.note.trim() : "" }]
        : []
    ),
  };
}

export function parseViewing(value: unknown): WorkbenchViewing | null {
  if (!isRecord(value) || typeof value.task_id !== "string") return null;
  const view = VIEWS.find((candidate) => candidate === value.view);
  if (!view) return null;
  const item = typeof value.item === "string" ? value.item.trim().slice(0, 200) : "";
  return { task_id: value.task_id, view, ...(item ? { item } : {}) };
}
