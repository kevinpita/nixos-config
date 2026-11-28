import type { ExtensionAPI } from "@oh-my-pi/pi-coding-agent";
import type { Decision } from "./form";

export function decisionSchema(pi: ExtensionAPI, minimum = 0) {
	const z = pi.zod;
	const text = z.string().trim().min(1);
	const question = z.object({ context: z.string(), question: text, options: z.array(text) });
	return z.object({ decisions: z.array(question).min(minimum) });
}

export function formatAnswers(decisions: Decision[], answers: string[]): string {
	return decisions.map(({ question }, index) => `Question: ${question}\nAnswer: ${answers[index]}`).join("\n\n");
}
