import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import { registerFallback } from "./fallback";
import { showDecisions } from "./form";
import { decisionSchema, formatAnswers } from "./schema";

export default function decisions(pi: ExtensionAPI) {
	const automaticEnabled = registerFallback(pi);
	pi.registerTool({
		name: "decisions",
		label: "Decisions",
		description: "When work needs a decision from the user, open this form instead of listing questions in chat. Group related decisions in one call. For each question give only the context needed to answer, including what the options change. Supply distinct options, or an empty list for a written answer. Do not call for ordinary answers or optional next steps. If the form is disabled, ask in chat.",
		loadMode: "essential",
		approval: "read",
		parameters: decisionSchema(pi, 1),
		async execute(_callId, { decisions }, signal, _update, ctx) {
			if (ctx.mode !== "tui" || ctx.agent.kind !== "main") throw new Error("No interactive decision screen. Return the questions to the caller without choosing answers.");
			if (!automaticEnabled(ctx)) throw new Error("Decision screens are off for this session. Ask the user in chat instead.");
			const answers = await showDecisions(ctx, decisions, signal);
			if (!answers) {
				if (!signal?.aborted) ctx.abort();
				return { content: [{ type: "text", text: "Dismissed. No answers submitted." }], details: {} };
			}
			return { content: [{ type: "text", text: formatAnswers(decisions, answers) }], details: {} };
		},
	});
}
