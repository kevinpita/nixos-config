import type { ExtensionContext, ExtensionTheme, KeybindingsManager } from "@oh-my-pi/pi-coding-agent";
import { jsx, type KeyEvent, type PasteEvent, signal as reactive, untrack } from "@oh-my-pi/pi-tui";
import { truncate, visibleWidth, wrap, wrapChars } from "@oh-my-pi/pi-tui/text/width";

/** One question for the user. Empty `options` asks for a written answer. */
export type Decision = { context: string; question: string; options: string[] };

/** Row index of a decision's text box: the written answer, or the alternative to its options. */
const TEXT_ROW = -1;

type Step = { kind: "question"; index: number; row: number } | { kind: "review"; answers: string[] };

interface Draft {
	/** Chosen option index, `TEXT_ROW` when the written alternative is the answer, undefined when unanswered. */
	choice: number | undefined;
	/** Graphemes of the text box. */
	text: string[];
	cursor: number;
}

interface Layout {
	lines: string[];
	focus?: { start: number; end: number };
}

const segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" });

function graphemes(text: string): string[] {
	return Array.from(segmenter.segment(text), part => part.segment);
}

function isTyping(key: KeyEvent): key is KeyEvent & { text: string } {
	return key.text !== undefined && key.text !== "" && !/^(?:ctrl|alt|super)\+/.test(key.id);
}

/** Ask one question at a time. Send the answers together only after confirmation. */
export async function showDecisions(
	ctx: ExtensionContext,
	decisions: Decision[],
	signal?: AbortSignal,
): Promise<string[] | undefined> {
	if (!ctx.hasUI || ctx.mode !== "tui") throw new Error("The decision form needs the interactive terminal UI.");
	if (decisions.length === 0) return [];
	try {
		return await ctx.ui.custom<string[] | undefined>(
			(ui, theme, keybindings, done) =>
				new DecisionForm(decisions, () => ui.size(), theme, keybindings, done).node(),
			{ overlay: true, fullscreen: true, signal },
		);
	} catch (error) {
		if (signal?.aborted || (error instanceof DOMException && error.name === "AbortError")) return undefined;
		throw error;
	}
}

class DecisionForm {
	readonly #decisions: Decision[];
	readonly #drafts: Draft[];
	#step: Step;
	readonly #size: () => { readonly columns: number; readonly rows: number };
	readonly #theme: ExtensionTheme;
	readonly #keys: KeybindingsManager;
	readonly #done: (answers: string[] | undefined) => void;
	readonly #revision = reactive(0);
	#pageRows = 1;
	#scroll = 0;
	#closed = false;
	#followFocus = false;
	#notice: string | undefined;

	constructor(
		decisions: Decision[],
		size: () => { readonly columns: number; readonly rows: number },
		theme: ExtensionTheme,
		keys: KeybindingsManager,
		done: (answers: string[] | undefined) => void,
	) {
		this.#decisions = decisions;
		this.#drafts = decisions.map(() => ({ choice: undefined, text: [], cursor: 0 }));
		this.#step = { kind: "question", index: 0, row: decisions[0]!.options.length > 0 ? 0 : TEXT_ROW };
		this.#size = size;
		this.#theme = theme;
		this.#keys = keys;
		this.#done = done;
	}

	node() {
		return jsx("canvas", {
			paint: (width: number) => this.#paint(width),
			onKey: (key: KeyEvent) => this.#onKey(key),
			onPaste: (paste: PasteEvent) => this.#onPaste(paste),
		});
	}

	#answer(index: number): string | undefined {
		const decision = this.#decisions[index]!;
		const draft = this.#drafts[index]!;
		const written = draft.text.join("").trim() || undefined;
		if (decision.options.length === 0) return written;
		if (draft.choice === TEXT_ROW) return written;
		return draft.choice === undefined ? undefined : decision.options[draft.choice];
	}

	#close(answers: string[] | undefined): void {
		if (this.#closed) return;
		this.#closed = true;
		this.#done(answers);
	}

	// ─── Keys ───────────────────────────────────────────────────────────────

	#onKey(key: KeyEvent): boolean {
		if (key.kind === "release" || this.#closed) return true;
		this.#notice = undefined;
		this.#handleKey(key);
		this.#revision.set(untrack(this.#revision) + 1);
		return true;
	}

	#onPaste(paste: PasteEvent): boolean {
		const step = this.#step;
		if (this.#closed || step.kind !== "question" || step.row !== TEXT_ROW) return true;
		this.#notice = undefined;
		this.#insert(step.index, graphemes(paste.text.replace(/\s*[\r\n]+\s*/g, " ")));
		this.#followFocus = true;
		this.#revision.set(untrack(this.#revision) + 1);
		return true;
	}

	#handleKey(key: KeyEvent): void {
		const keys = this.#keys;
		if (key.id === "escape" || keys.matches(key, "tui.select.cancel")) return this.#close(undefined);
		const page = keys.matches(key, "tui.select.pageDown") ? 1 : keys.matches(key, "tui.select.pageUp") ? -1 : 0;
		if (page) {
			this.#followFocus = false;
			this.#scroll += page * this.#pageRows;
			return;
		}
		const step = this.#step;
		if (key.id === "shift+tab") {
			const previous = (step.kind === "review" ? this.#decisions.length : step.index) - 1;
			if (previous >= 0) this.#showQuestion(previous);
			return;
		}
		const confirm = keys.matches(key, "tui.select.confirm");
		if (step.kind === "review") {
			if (confirm && key.kind === "press" && !key.afterPaste) this.#close(step.answers);
			return;
		}
		if (key.id === "tab") return this.#advance(step.index);
		this.#followFocus = true;
		const optionCount = this.#decisions[step.index]!.options.length;
		const row = step.row === TEXT_ROW ? optionCount : step.row;
		const move = keys.matches(key, "tui.select.up") ? -1 : keys.matches(key, "tui.select.down") ? 1 : 0;
		if (move) {
			const next = Math.max(0, Math.min(optionCount, row + move));
			step.row = next === optionCount ? TEXT_ROW : next;
		} else if (step.row === TEXT_ROW) {
			this.#textKey(step.index, key);
		} else if (key.id === "space" || (confirm && key.kind === "press" && !key.afterPaste)) {
			this.#drafts[step.index]!.choice = step.row;
			if (confirm) this.#advance(step.index);
		}
	}

	#textKey(index: number, key: KeyEvent): void {
		const keys = this.#keys;
		const draft = this.#drafts[index]!;
		const { text, cursor } = draft;
		const wordStart = (): number => {
			let at = cursor;
			while (at > 0 && text[at - 1]!.trim() === "") at--;
			while (at > 0 && text[at - 1]!.trim() !== "") at--;
			return at;
		};
		const wordEnd = (): number => {
			let at = cursor;
			while (at < text.length && text[at]!.trim() === "") at++;
			while (at < text.length && text[at]!.trim() !== "") at++;
			return at;
		};
		if (keys.matches(key, "tui.input.submit")) {
			if (key.kind !== "press" || key.afterPaste) return;
			if (text.join("").trim() === "") {
				this.#notice = "Write an answer first.";
				return;
			}
			if (this.#decisions[index]!.options.length > 0) draft.choice = TEXT_ROW;
			return this.#advance(index);
		}
		if (keys.matches(key, "tui.editor.cursorLeft")) draft.cursor = Math.max(0, cursor - 1);
		else if (keys.matches(key, "tui.editor.cursorRight")) draft.cursor = Math.min(text.length, cursor + 1);
		else if (keys.matches(key, "tui.editor.cursorWordLeft")) draft.cursor = wordStart();
		else if (keys.matches(key, "tui.editor.cursorWordRight")) draft.cursor = wordEnd();
		else if (keys.matches(key, "tui.editor.cursorLineStart")) draft.cursor = 0;
		else if (keys.matches(key, "tui.editor.cursorLineEnd")) draft.cursor = text.length;
		else if (keys.matches(key, "tui.editor.deleteCharBackward")) this.#delete(index, Math.max(0, cursor - 1), cursor);
		else if (keys.matches(key, "tui.editor.deleteCharForward"))
			this.#delete(index, cursor, Math.min(text.length, cursor + 1));
		else if (keys.matches(key, "tui.editor.deleteWordBackward")) this.#delete(index, wordStart(), cursor);
		else if (keys.matches(key, "tui.editor.deleteWordForward")) this.#delete(index, cursor, wordEnd());
		else if (keys.matches(key, "tui.editor.deleteToLineStart")) this.#delete(index, 0, cursor);
		else if (keys.matches(key, "tui.editor.deleteToLineEnd")) this.#delete(index, cursor, text.length);
		else if (isTyping(key)) this.#insert(index, graphemes(key.text));
	}

	#insert(index: number, added: string[]): void {
		if (added.length === 0) return;
		const draft = this.#drafts[index]!;
		draft.text.splice(draft.cursor, 0, ...added);
		draft.cursor += added.length;
		this.#syncChoice(index);
	}

	#delete(index: number, from: number, to: number): void {
		const draft = this.#drafts[index]!;
		if (to <= from) return;
		draft.text.splice(from, to - from);
		draft.cursor = from;
		this.#syncChoice(index);
	}

	/** Typing the alternative makes it the answer; clearing it leaves the question unanswered. */
	#syncChoice(index: number): void {
		const draft = this.#drafts[index]!;
		if (this.#decisions[index]!.options.length === 0) return;
		if (draft.text.join("").trim() !== "") draft.choice = TEXT_ROW;
		else if (draft.choice === TEXT_ROW) draft.choice = undefined;
	}

	#advance(index: number): void {
		if (index + 1 < this.#decisions.length) return this.#showQuestion(index + 1);
		const answers: string[] = [];
		for (let question = 0; question < this.#decisions.length; question++) {
			const answer = this.#answer(question);
			if (answer === undefined) {
				this.#showQuestion(question);
				this.#notice = "Answer this question before sending.";
				return;
			}
			answers.push(answer);
		}
		this.#step = { kind: "review", answers };
		this.#resetScroll();
	}

	#showQuestion(index: number): void {
		const decision = this.#decisions[index]!;
		const draft = this.#drafts[index]!;
		this.#step = { kind: "question", index, row: draft.choice ?? (decision.options.length > 0 ? 0 : TEXT_ROW) };
		this.#resetScroll();
	}

	#resetScroll(): void {
		this.#scroll = 0;
		this.#followFocus = false;
	}

	// ─── Painting ───────────────────────────────────────────────────────────

	#paint(width: number): readonly string[] {
		this.#revision();
		const { rows: height } = this.#size();
		if (height <= 0 || width <= 0) return [];
		const theme = this.#theme;
		const ascii = theme.symbols.preset === "ascii";
		const framed = width >= 24 && height >= 12;
		const dialogWidth = Math.min(76, width - (width >= 24 ? 4 : 0));
		const inset = framed ? 3 : 0;
		const contentWidth = dialogWidth - inset * 2;
		const { lines, focus } = this.#layout(contentWidth);
		const footerRows = height >= 4 ? 1 : 0;
		const bodyHeight = height - (framed ? 4 : 0) - footerRows;
		const overflow = lines.length > bodyHeight;
		const showScroll = overflow && bodyHeight > 2;
		const viewHeight = bodyHeight - (showScroll ? 1 : 0);
		this.#pageRows = Math.max(1, viewHeight - 1);
		if (this.#followFocus && focus) {
			if (focus.start < this.#scroll) this.#scroll = focus.start;
			else if (focus.end >= this.#scroll + viewHeight)
				this.#scroll = Math.max(focus.start, focus.end - viewHeight + 1);
		}
		this.#scroll = Math.max(0, Math.min(this.#scroll, lines.length - viewHeight));
		const body = lines.slice(this.#scroll, this.#scroll + viewHeight);
		if (showScroll) {
			const above = this.#scroll > 0;
			const below = this.#scroll + viewHeight < lines.length;
			const hint = above && below ? "PgUp/PgDn" : above ? "PgUp" : "PgDn";
			body.push(theme.style("muted", `${hint}  Scroll`));
		}
		if (footerRows) {
			if (framed) body.push("");
			body.push(this.#footer(contentWidth));
		}
		const left = " ".repeat(Math.floor((width - dialogWidth) / 2));
		const edge = (text: string) => theme.style("borderMuted", text);
		const side = edge(ascii ? "|" : "│");
		const rows = body.map(row => {
			const content = truncate(row, contentWidth, ascii ? "..." : "…", framed);
			return framed ? `${left}${side}  ${content}  ${side}` : `${left}${content}`;
		});
		if (framed) {
			const rule = (ascii ? "-" : "─").repeat(dialogWidth - 2);
			rows.unshift(left + edge(`${ascii ? "+" : "╭"}${rule}${ascii ? "+" : "╮"}`), `${left}${side}${" ".repeat(dialogWidth - 2)}${side}`);
			rows.push(left + edge(`${ascii ? "+" : "╰"}${rule}${ascii ? "+" : "╯"}`));
		}
		const centered = Array<string>(height).fill("");
		let top = Math.floor((height - rows.length) / 2);
		for (const row of rows) centered[top++] = row;
		return centered;
	}

	#footer(width: number): string {
		const theme = this.#theme;
		const step = this.#step;
		const review = step.kind === "review";
		const back = review || step.index > 0;
		const hasOptions = !review && this.#decisions[step.index]!.options.length > 0;
		const action = review
			? (step.answers.length === 1 ? "Send answer" : "Send answers")
			: (step.index + 1 === this.#decisions.length ? "Review" : "Continue");
		const primary = theme.style("accent strong", `Enter  ${action}`);
		if (this.#notice) return theme.style("warning", this.#notice);
		const move = theme.symbols.preset === "ascii" ? "Up/Down  Move" : "↑↓  Move";
		const hints = [back ? "Shift+Tab  Back" : "", "Esc  Cancel", hasOptions ? move : ""];
		let controls = "";
		for (const hint of hints) {
			if (!hint) continue;
			const next = controls ? `${controls}   ${hint}` : hint;
			if (next.length + 2 + visibleWidth(primary) <= width) controls = next;
		}
		return theme.style("muted", controls) + " ".repeat(Math.max(0, width - controls.length - visibleWidth(primary))) + primary;
	}

	#layout(width: number): Layout {
		const theme = this.#theme;
		const step = this.#step;
		if (step.kind === "review") {
			const title = step.answers.length === 1 ? "Review your answer" : "Review your answers";
			const lines = [theme.style("strong", title)];
			step.answers.forEach((answer, index) => {
				lines.push("", ...this.#wrapText(this.#decisions[index]!.question, width).map(row => theme.style("muted", row)));
				lines.push(...this.#wrapText(answer, width));
			});
			return { lines };
		}
		const { context, question, options } = this.#decisions[step.index]!;
		const draft = this.#drafts[step.index]!;
		const lines: string[] = [];
		if (this.#decisions.length > 1) {
			lines.push(theme.style("muted", `Question ${step.index + 1} of ${this.#decisions.length}`), "");
		}
		lines.push(...this.#wrapText(question, width).map(row => theme.style("strong", row)), "");
		if (context.trim() !== "") {
			lines.push(...this.#wrapText(context.trim(), width).map(row => theme.style("muted", row)), "");
		}
		let focus: Layout["focus"];
		const ascii = theme.symbols.preset === "ascii";
		const prefixWidth = width >= 6 ? 4 : 0;
		const option = (label: string, row: number) => {
			const focused = step.row === row;
			const chosen = draft.choice === row;
			const mark = chosen ? (ascii ? "*" : "●") : (ascii ? "o" : "○");
			const prefix = prefixWidth === 0 ? "" : `${focused ? (ascii ? ">" : "›") : " "} ${mark} `;
			const start = lines.length;
			this.#wrapText(label, width - prefixWidth).forEach((part, index) => {
				const text = (index === 0 ? prefix : " ".repeat(prefixWidth)) + part;
				lines.push(focused
					? theme.style("selectedBg strong", truncate(text, width, ascii ? "..." : "…", true))
					: chosen ? theme.style("accent strong", text) : text);
			});
			if (focused) focus = { start, end: lines.length - 1 };
		};
		options.forEach(option);
		if (options.length > 0) option("Write my own answer", TEXT_ROW);
		if (step.row === TEXT_ROW || draft.choice === TEXT_ROW) {
			const focused = step.row === TEXT_ROW;
			const indent = " ".repeat(options.length > 0 ? prefixWidth : 0);
			const { rows, caret } = this.#input(draft, focused, width - indent.length);
			if (focused && (caret > 0 || focus === undefined)) {
				focus = { start: lines.length + caret, end: lines.length + caret };
			} else if (focused && focus) {
				focus.end = lines.length;
			}
			for (const row of rows) lines.push(indent + row);
		}
		return { lines, focus };
	}

	#wrapText(text: string, width: number): string[] {
		const rows = text.split("\n").flatMap(line => (line === "" ? [""] : wrap(line, Math.max(1, width))));
		return rows.length > 0 ? rows : [""];
	}

	/** A text box: hard-wrapped so every typed space and the caret stay visible. */
	#input(draft: Draft, focused: boolean, width: number): { rows: string[]; caret: number } {
		const theme = this.#theme;
		if (draft.text.length === 0) {
			const placeholder = ` ${theme.style("muted", "Type your answer")}`;
			return { rows: wrapChars(theme.inverse(" ") + placeholder, width), caret: 0 };
		}
		if (!focused) return { rows: wrapChars(draft.text.join(""), width), caret: 0 };
		const before = draft.text.slice(0, draft.cursor).join("");
		const at = theme.inverse(draft.text[draft.cursor] ?? " ");
		const after = draft.text.slice(draft.cursor + 1).join("");
		return {
			rows: wrapChars(before + at + after, width),
			caret: wrapChars(before + at, width).length - 1,
		};
	}
}
