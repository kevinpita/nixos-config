/**
 * When a final reply asks the user to decide something in prose instead of
 * calling the `decisions` tool, read those questions out of the reply with the
 * tiny model role and open the same form. Submitting sends the answers to the
 * session as the user's next message; dismissing sends nothing.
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

const SYSTEM_PROMPT = `You read the final reply that an AI coding assistant sent to its user. List the decisions the reply asks the user to make before the work can go on: a choice between approaches, a yes or no on a proposed action, or a fact or preference that only the user knows.

Do not list:
- answers, explanations, or reports of finished work;
- recommendations or optional offers of more work ("I can also...", "let me know if...");
- rhetorical questions, and questions that the reply quotes, reports, or answers itself.

Reply with JSON only, in this shape: {"decisions":[{"context":"...","question":"...","options":["..."]}]}
- question: the decision as one direct question.
- context: what the user needs from the reply to answer, in one or two short sentences, including what each option changes. Use "" when the question stands alone.
- options: the choices that the reply offers, short and distinct, in the reply's order. For a yes or no question, the two outcomes. Use [] when the reply asks for a written answer.

Use only facts and choices that are in the reply. Write in the language of the reply. Reply {"decisions":[]} when the reply asks for no decision.`;

/** Only the final, uninterrupted assistant text is a candidate for a decision form. */
function finalReply(messages: AgentEndEvent["messages"]): AssistantMessage | undefined {
	const last = messages.at(-1);
	if (last?.role !== "assistant" || last.stopReason !== "stop") return undefined;
	if (last.content.some(block => block.type === "toolCall")) return undefined;
	return last;
}

function textOf(message: AssistantMessage): string {
	return message.content
		.flatMap(block => (block.type === "text" ? [block.text] : []))
		.join("\n")
		.trim();
}

export function registerFallback(pi: ExtensionAPI): void {
	const schema = decisionSchema(pi);
	const seen = new WeakSet<AssistantMessage>();
	let pending: AbortController | undefined;

	const cancel = () => {
		pending?.abort();
		pending = undefined;
	};

	const extract = async (ctx: ExtensionContext, reply: string, signal: AbortSignal): Promise<Decision[]> => {
		const model = ctx.models.resolve("@tiny");
		if (!model) return [];
		const blocked = () => cfgOffline.get(settings) && model.provider !== ctx.models.current()?.provider;
		if (blocked()) return [];
		const sessionId = ctx.sessionManager.getSessionId();
		if (!(await ctx.modelRegistry.getApiKey(model, sessionId, { signal })) || blocked()) return [];
		const response = await completeSimple(
			model,
			{
				systemPrompt: [SYSTEM_PROMPT],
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

	const offer = async (ctx: ExtensionContext, reply: string, controller: AbortController) => {
		const { signal } = controller;
		const sessionId = ctx.sessionManager.getSessionId();
		const live = () => !signal.aborted && pending === controller && ctx.sessionManager.getSessionId() === sessionId;
		let decisions: Decision[];
		try {
			decisions = await extract(ctx, reply, signal);
		} catch (error) {
			if (!signal.aborted) pi.logger.debug("decisions: extraction failed", { error: String(error) });
			if (pending === controller) pending = undefined;
			return;
		}
		try {
			if (decisions.length === 0 || !live() || ctx.ui.getEditorText().trim()) return;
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

	pi.on("agent_end", (event, ctx) => {
		cancel();
		if (event.willContinue || ctx.mode !== "tui" || !ctx.hasUI || ctx.agent.kind !== "main") return;
		if (ctx.hasPendingMessages()) return;
		const message = finalReply(event.messages);
		if (!message || seen.has(message)) return;
		seen.add(message);
		const reply = textOf(message);
		if (!reply) return;
		const controller = new AbortController();
		pending = controller;
		void offer(ctx, reply, controller);
	});
	pi.on("input", cancel);
	pi.on("agent_start", cancel);
	pi.on("session_switch", cancel);
	pi.on("session_clear", cancel);
	pi.on("session_branch", cancel);
	pi.on("session_tree", cancel);
	pi.on("session_shutdown", cancel);
}
