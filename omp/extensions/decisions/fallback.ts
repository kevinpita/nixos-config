/**
 * Read decisions from a finished reply after a turn or on user request.
 * Use the tiny model role to extract questions for the same decision form.
 * Submitting sends the answers as the user's next message. Dismissing sends nothing.
 */

import { type AssistantMessage, completeSimple } from "@oh-my-pi/pi-ai";
import type { AgentEndEvent, ExtensionAPI, ExtensionContext } from "@oh-my-pi/pi-coding-agent";
import { cfgOffline } from "@oh-my-pi/pi-coding-agent/config/auxiliary-model-policy";
import { settings } from "@oh-my-pi/pi-coding-agent/config/settings";
import { type Decision, showDecisions } from "./form";
import { decisionSchema, formatAnswers } from "./schema";

const MAX_REPLY_CHARS = 12_000;
const MAX_OUTPUT_TOKENS = 2048;
const EXTRACT_TIMEOUT_MS = 30_000;
const MODE_ENTRY = "decisions-automatic";
const MODE_INSTRUCTIONS = {
	auto: 'Only list decisions needed before the work can continue. Exclude optional offers ("I can also...", "let me know if...").',
	manual: "The user asked to open the form for this reply. Include optional questions and offers that the user can respond to. Do not invent a question.",
};

const SYSTEM_PROMPT = `You read the final reply that an AI coding assistant sent to its user. List the decisions or questions it asks the user to answer: a choice between approaches, a yes or no on a proposed action, or a fact or preference that only the user knows.

Do not list:
- answers, explanations, or reports of finished work;
- rhetorical questions, and questions that the reply quotes, reports, or answers itself.

Reply with JSON only, in this shape: {"decisions":[{"context":"...","question":"...","options":["..."]}]}
- question: the decision as one direct question.
- context: what the user needs from the reply to answer, in one or two short sentences, including what each option changes. Use "" when the question stands alone.
- options: the choices that the reply offers, short and distinct, in the reply's order. For a yes or no question, the two outcomes. Use [] when the reply asks for a written answer.

Use only facts and choices that are in the reply. Write in the language of the reply. Reply {"decisions":[]} when the reply asks for no decision.`;

/** Only the final, uninterrupted assistant text is a candidate for a decision form. */
function isFinalReply(message: AgentEndEvent["messages"][number] | undefined): message is AssistantMessage {
	return message?.role === "assistant" && message.stopReason === "stop" && !message.content.some(block => block.type === "toolCall");
}

function textOf(message: AssistantMessage): string {
	return message.content
		.flatMap(block => (block.type === "text" ? [block.text] : []))
		.join("\n")
		.trim();
}

export function registerFallback(pi: ExtensionAPI) {
	const schema = decisionSchema(pi);
	const modeSchema = pi.zod.object({ sessionId: pi.zod.string(), enabled: pi.zod.boolean() });
	const seen = new WeakSet<AssistantMessage>();
	let pending: AbortController | undefined;
	let mode: { sessionId: string; enabled: boolean } | undefined;

	const automaticEnabled = ({ sessionManager }: ExtensionContext): boolean => {
		const sessionId = sessionManager.getSessionId();
		if (mode?.sessionId !== sessionId) {
			const entry = sessionManager.getEntries().findLast(entry => entry.type === "custom" && entry.customType === MODE_ENTRY);
			const saved = modeSchema.safeParse(entry?.type === "custom" ? entry.data : undefined).data;
			mode = saved?.sessionId === sessionId ? saved : { sessionId, enabled: true };
		}
		return mode.enabled;
	};

	const cancel = () => {
		pending?.abort();
		pending = undefined;
	};

	const extract = async (ctx: ExtensionContext, reply: string, source: keyof typeof MODE_INSTRUCTIONS, signal: AbortSignal): Promise<Decision[]> => {
		const model = ctx.models.resolve("@tiny");
		if (!model) throw new Error("No model is configured for @tiny.");
		const checkPolicy = () => {
			if (cfgOffline.get(settings) && model.provider !== ctx.models.current()?.provider) {
				throw new Error("Offline mode blocks the @tiny provider.");
			}
		};
		checkPolicy();
		const sessionId = ctx.sessionManager.getSessionId();
		if (!(await ctx.modelRegistry.getApiKey(model, sessionId, { signal }))) throw new Error("No API key for the @tiny model.");
		checkPolicy();
		const response = await completeSimple(
			model,
			{
				systemPrompt: [SYSTEM_PROMPT, MODE_INSTRUCTIONS[source]],
				messages: [{ role: "user", content: reply.slice(-MAX_REPLY_CHARS), timestamp: Date.now() }],
			},
			{
				apiKey: ctx.modelRegistry.resolver(model, sessionId),
				sessionId,
				maxTokens: MAX_OUTPUT_TOKENS,
				disableReasoning: true,
				signal: AbortSignal.any([signal, AbortSignal.timeout(EXTRACT_TIMEOUT_MS)]),
			},
		);
		if (response.stopReason !== "stop") {
			throw new Error(response.errorMessage ?? `extraction stopped: ${response.stopReason}`);
		}
		const text = textOf(response);
		const parsed = schema.safeParse(JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1)));
		if (!parsed.success) throw new Error(parsed.error.message);
		return parsed.data.decisions;
	};

	const offer = async (ctx: ExtensionContext, reply: string, source: keyof typeof MODE_INSTRUCTIONS, controller: AbortController) => {
		const { signal } = controller;
		const sessionId = ctx.sessionManager.getSessionId();
		const live = () => !signal.aborted && pending === controller && ctx.sessionManager.getSessionId() === sessionId;
		let decisions: Decision[];
		try {
			decisions = await extract(ctx, reply, source, signal);
		} catch (error) {
			if (live()) {
				const reason = error instanceof Error ? error.message : String(error);
				if (source === "manual") ctx.ui.notify(`Could not read decisions: ${reason}`, "warning");
				else pi.logger.debug("decisions: extraction failed", { error: reason });
			}
			if (pending === controller) pending = undefined;
			return;
		}
		try {
			if (!live() || ctx.ui.getEditorText().trim()) return;
			if (decisions.length === 0) {
				if (source === "manual") ctx.ui.notify("No decisions found in the last reply.", "info");
				return;
			}
			const answers = await showDecisions(ctx, decisions, signal);
			if (!answers || !live()) return;
			pending = undefined;
			await pi.sendUserMessage(formatAnswers(decisions, answers));
		} catch (error) {
			if (!signal.aborted) ctx.ui.notify(`Decision answers not sent: ${error instanceof Error ? error.message : String(error)}`, "warning");
		} finally {
			if (pending === controller) pending = undefined;
		}
	};

	const startOffer = (ctx: ExtensionContext, reply: string, source: keyof typeof MODE_INSTRUCTIONS) => {
		cancel();
		const controller = new AbortController();
		pending = controller;
		void offer(ctx, reply, source, controller);
	};

	pi.registerCommand("decisions", {
		description: "Open decisions from the last reply, or use on/off for this session",
		async handler(args, ctx) {
			if (ctx.mode !== "tui" || !ctx.hasUI || ctx.agent.kind !== "main") return;
			const action = args.trim();
			if (action === "on" || action === "off") {
				const enabled = action === "on";
				if (!enabled) cancel();
				if (automaticEnabled(ctx) !== enabled) {
					const next = { sessionId: ctx.sessionManager.getSessionId(), enabled };
					pi.appendEntry(MODE_ENTRY, next);
					mode = next;
				}
				ctx.ui.notify(`Automatic decision screens are ${action} for this session.`, "info");
				return;
			}
			if (action) {
				ctx.ui.notify("Use /decisions, /decisions on, or /decisions off.", "warning");
				return;
			}
			if (!ctx.isIdle() || ctx.hasPendingMessages()) {
				ctx.ui.notify("Wait for the current turn to finish before opening decisions.", "info");
				return;
			}
			const session = ctx.sessionManager;
			for (let entry = session.getLeafEntry(); entry; entry = entry.parentId ? session.getEntry(entry.parentId) : undefined) {
				if (entry.type === "reset_boundary") break;
				if (entry.type !== "message" || !isFinalReply(entry.message)) continue;
				const reply = textOf(entry.message);
				if (!reply) continue;
				startOffer(ctx, reply, "manual");
				return;
			}
			ctx.ui.notify("There is no finished assistant reply to check.", "info");
		},
	});

	pi.on("agent_end", (event, ctx) => {
		cancel();
		if (event.willContinue || ctx.mode !== "tui" || !ctx.hasUI || ctx.agent.kind !== "main") return;
		if (ctx.hasPendingMessages() || !automaticEnabled(ctx)) return;
		const message = event.messages.at(-1);
		if (!isFinalReply(message) || seen.has(message)) return;
		seen.add(message);
		const reply = textOf(message);
		if (!reply) return;
		startOffer(ctx, reply, "auto");
	});
	pi.on("input", cancel);
	pi.on("agent_start", cancel);
	pi.on("session_switch", () => {
		cancel();
		mode = undefined;
	});
	pi.on("session_clear", cancel);
	pi.on("session_branch", cancel);
	pi.on("session_tree", cancel);
	pi.on("session_shutdown", cancel);
	return automaticEnabled;
}
