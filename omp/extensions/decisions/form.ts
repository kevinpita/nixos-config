import type { ExtensionContext, ExtensionTheme, KeybindingsManager } from "@oh-my-pi/pi-coding-agent";
import { jsx, type KeyEvent, type PasteEvent, signal as reactive, untrack } from "@oh-my-pi/pi-tui";
import { truncate, visibleWidth, wrap, wrapChars } from "@oh-my-pi/pi-tui/text/width";

/** One question for the user. Empty `options` asks for a written answer. */
export type Decision = { context: string; question: string; options: string[] };

/** Row index of a decision's text box: the written answer, or the alternative to its options. */
const TEXT_ROW = -1;

type Item = { readonly decision: number; readonly row: number } | "submit";

interface Draft {
	/** Chosen option index, `TEXT_ROW` when the written alternative is the answer, undefined when unanswered. */
	choice: number | undefined;
	/** Graphemes of the text box. */
	text: string[];
	cursor: number;
}

interface Layout {
	lines: string[];
	/** Body line range of each focus item, by item index. */
	spans: { start: number; end: number }[];
	/** First body line of each decision's heading (its group's context for the first of a group). */
	anchors: number[];
}

const segmenter = new Intl.Segmenter(undefined, { granularity: "grapheme" });

function graphemes(text: string): string[] {
	return Array.from(segmenter.segment(text), part => part.segment);
}

function isTyping(key: KeyEvent): key is KeyEvent & { text: string } {
	return key.text !== undefined && key.text !== "" && !/^(?:ctrl|alt|super)\+/.test(key.id);
}

/**
 * Show `decisions` in a full-screen form and resolve the answers in question order once the user
 * presses Enter on Submit with every question answered. Escape (or `signal`) resolves undefined.
 */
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
	readonly #items: Item[] = [];
	readonly #size: () => { readonly columns: number; readonly rows: number };
	readonly #theme: ExtensionTheme;
	readonly #keys: KeybindingsManager;
	readonly #done: (answers: string[] | undefined) => void;
	readonly #revision = reactive(0);
	#focus = 0;
	#scroll = 0;
	#reading = false;
	#closed = false;
	/** Set by a refused submit: unanswered questions are flagged from then on. */
	#flagged = false;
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
		decisions.forEach((decision, index) => {
			decision.options.forEach((_, row) => this.#items.push({ decision: index, row }));
			this.#items.push({ decision: index, row: TEXT_ROW });
		});
		this.#items.push("submit");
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

	#answeredCount(): number {
		return this.#decisions.reduce((count, _, index) => count + (this.#answer(index) === undefined ? 0 : 1), 0);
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
		const item = this.#items[this.#focus]!;
		if (this.#closed || item === "submit" || item.row !== TEXT_ROW) return true;
		this.#insert(item.decision, graphemes(paste.text.replace(/\s*[\r\n]+\s*/g, " ")));
		this.#revision.set(untrack(this.#revision) + 1);
		return true;
	}

	#handleKey(key: KeyEvent): void {
		const keys = this.#keys;
		if (key.id === "escape" || keys.matches(key, "tui.select.cancel")) return this.#close(undefined);
		const page = keys.matches(key, "tui.select.pageDown") ? 1 : keys.matches(key, "tui.select.pageUp") ? -1 : 0;
		if (page) {
			this.#reading = true;
			this.#scroll += page * Math.max(1, this.#size().rows - 3);
			return;
		}
		if (this.#reading) {
			this.#reading = false;
			return;
		}
		if (key.id === "tab") return this.#jumpQuestion(1);
		if (key.id === "shift+tab") return this.#jumpQuestion(-1);
		if (keys.matches(key, "tui.select.up")) return this.#moveFocus(-1);
		if (keys.matches(key, "tui.select.down")) return this.#moveFocus(1);
		const item = this.#items[this.#focus]!;
		if (item === "submit") {
			// Enter sent along with a paste was typed before the paste landed: it never submits.
			if (keys.matches(key, "tui.select.confirm") && !key.afterPaste) this.#submit();
			return;
		}
		if (item.row === TEXT_ROW) return this.#textKey(item.decision, key);
		if (key.id === "space") {
			this.#drafts[item.decision]!.choice = item.row;
		} else if (keys.matches(key, "tui.select.confirm")) {
			this.#drafts[item.decision]!.choice = item.row;
			this.#jumpQuestion(1);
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
			if (this.#decisions[index]!.options.length > 0 && text.join("").trim() !== "") draft.choice = TEXT_ROW;
			return this.#jumpQuestion(1);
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

	#moveFocus(delta: number): void {
		this.#focus = Math.max(0, Math.min(this.#items.length - 1, this.#focus + delta));
	}

	/** Focus the next or previous question at its answer; past the last question, the Submit row. */
	#jumpQuestion(delta: number): void {
		const item = this.#items[this.#focus]!;
		const current = item === "submit" ? this.#decisions.length : item.decision;
		const target = current + delta;
		if (target >= this.#decisions.length) this.#focus = this.#items.length - 1;
		else this.#focusQuestion(Math.max(0, target));
	}

	#focusQuestion(index: number): void {
		const choice = this.#drafts[index]!.choice;
		const row = choice ?? (this.#decisions[index]!.options.length > 0 ? 0 : TEXT_ROW);
		this.#focus = this.#items.findIndex(item => item !== "submit" && item.decision === index && item.row === row);
	}

	#submit(): void {
		const answers = this.#decisions.map((_, index) => this.#answer(index));
		const missing = answers.findIndex(answer => answer === undefined);
		if (missing === -1) return this.#close(answers as string[]);
		this.#flagged = true;
		const left = answers.filter(answer => answer === undefined).length;
		this.#notice = `${left} unanswered: answer every question before submitting`;
		this.#focusQuestion(missing);
	}

	// ─── Painting ───────────────────────────────────────────────────────────

	#paint(width: number): readonly string[] {
		this.#revision();
		const height = this.#size().rows;
		if (height <= 0 || width <= 0) return [];
		const chrome = height >= 4;
		const bodyHeight = chrome ? height - 2 : height;
		const layout = this.#layout(width);
		if (!this.#reading) this.#scrollTo(layout, bodyHeight);
		this.#scroll = Math.max(0, Math.min(this.#scroll, layout.lines.length - bodyHeight));
		const body = layout.lines.slice(this.#scroll, this.#scroll + bodyHeight);
		while (body.length < bodyHeight) body.push("");
		const rows = chrome ? [this.#title(width), ...body, this.#footer(width, layout, bodyHeight)] : body;
		return rows.map(row => truncate(row, width));
	}

	/** Keep the focused row on screen, with its question (and the group context) above it when they fit. */
	#scrollTo(layout: Layout, bodyHeight: number): void {
		const span = layout.spans[this.#focus]!;
		const item = this.#items[this.#focus]!;
		const anchor = item === "submit" ? span.start : layout.anchors[item.decision]!;
		const top = span.end - anchor < bodyHeight ? anchor : span.start;
		if (top < this.#scroll) this.#scroll = top;
		if (span.end >= this.#scroll + bodyHeight) this.#scroll = Math.min(span.start, span.end - bodyHeight + 1);
	}

	#title(width: number): string {
		const theme = this.#theme;
		const count = this.#decisions.length;
		const left = `${theme.style("accent strong", " Decisions")}${theme.style("muted", `  ${this.#answeredCount()}/${count} answered`)}`;
		const right = this.#scroll > 0 ? theme.style("muted", "↑ more ") : "";
		return this.#spread(left, right, width);
	}

	#footer(width: number, layout: Layout, bodyHeight: number): string {
		const theme = this.#theme;
		const below = this.#scroll + bodyHeight < layout.lines.length ? theme.style("muted", "↓ more ") : "";
		const left = this.#notice
			? theme.style("warning", ` ${this.#notice}`)
			: theme.style(
					"dim",
					this.#reading ? " PgUp/PgDn scroll · Esc dismiss · Any other key returns to your answer" :
						" Esc dismiss · ↑↓ move · Enter choose · Tab next question · PgUp/PgDn scroll",
				);
		return this.#spread(truncate(left, Math.max(0, width - visibleWidth(below))), below, width);
	}

	#spread(left: string, right: string, width: number): string {
		const gap = width - visibleWidth(left) - visibleWidth(right);
		return gap > 0 ? `${left}${" ".repeat(gap)}${right}` : left;
	}

	#layout(width: number): Layout {
		const theme = this.#theme;
		const lines: string[] = [];
		const spans: Layout["spans"] = [];
		const anchors: number[] = [];
		const ascii = theme.symbols.preset === "ascii";
		const pointer = (focused: boolean) => (focused ? theme.style("accent", ascii ? " > " : " › ") : "   ");
		const mark = (chosen: boolean) =>
			theme.style(chosen ? "accent" : "muted", chosen ? (ascii ? "(*)" : "●") : ascii ? "( )" : "○");
		let item = 0;
		const place = (rows: string[]) => {
			spans[item++] = { start: lines.length, end: lines.length + rows.length - 1 };
			lines.push(...rows);
		};
		this.#decisions.forEach((decision, index) => {
			const draft = this.#drafts[index]!;
			const context = decision.context.trim();
			const opensGroup = index === 0 || context !== this.#decisions[index - 1]!.context.trim();
			if (opensGroup && index > 0) lines.push("");
			anchors[index] = lines.length;
			if (opensGroup && context !== "") {
				const bar = theme.style("accent", ascii ? "| " : "│ ");
				for (const row of this.#wrapText(context, width - 3)) lines.push(` ${bar}${row}`);
				lines.push("");
			}
			const unanswered = this.#flagged && this.#answer(index) === undefined;
			const number = `${index + 1}. `;
			const question = this.#beside(
				` ${theme.style("accent strong", number)}`,
				theme.style("strong", decision.question.trim()) + (unanswered ? theme.style("warning", "  (unanswered)") : ""),
				width,
			);
			lines.push(...question);
			decision.options.forEach((option, row) => {
				const focused = this.#focus === item;
				const chosen = draft.choice === row;
				const label = focused ? theme.style("accent strong", option) : chosen ? theme.style("strong", option) : option;
				place(this.#beside(`${pointer(focused)} ${mark(chosen)} `, label, width));
			});
			const focused = this.#focus === item;
			if (decision.options.length === 0) {
				place(this.#input(`${pointer(focused)} `, draft, focused, "type your answer", width));
			} else {
				const other = theme.style(focused ? "accent" : "muted", "Other:");
				const prefix = `${pointer(focused)} ${mark(draft.choice === TEXT_ROW)} ${other} `;
				place(this.#input(prefix, draft, focused, "write another answer", width));
			}
			lines.push("");
		});
		const ready = this.#answeredCount() === this.#decisions.length;
		const focused = this.#focus === item;
		const label = ascii ? "[ Submit ]" : "⏎ Submit";
		const button = focused ? theme.style("accent strong inverse", ` ${label} `) : theme.style("accent", ` ${label} `);
		const status = ready ? "" : theme.style("muted", `  ${this.#decisions.length - this.#answeredCount()} unanswered`);
		place([` ${button}${status}`]);
		return { lines, spans, anchors };
	}

	/** `content` word-wrapped beside `prefix`, continuation rows indented under the content. */
	#beside(prefix: string, content: string, width: number): string[] {
		const prefixWidth = visibleWidth(prefix);
		const rows = this.#wrapText(content, width - prefixWidth);
		const pad = " ".repeat(prefixWidth);
		return rows.map((row, index) => `${index === 0 ? prefix : pad}${row}`);
	}

	#wrapText(text: string, width: number): string[] {
		const rows = text.split("\n").flatMap(line => (line === "" ? [""] : wrap(line, Math.max(1, width))));
		return rows.length > 0 ? rows : [""];
	}

	/** A text box: hard-wrapped so every typed space and the caret stay visible. */
	#input(prefix: string, draft: Draft, focused: boolean, placeholder: string, width: number): string[] {
		const theme = this.#theme;
		let content: string;
		if (draft.text.length === 0) {
			content = focused ? `${theme.inverse(" ")}${theme.style("dim", placeholder)}` : theme.style("dim", placeholder);
		} else if (focused) {
			const before = draft.text.slice(0, draft.cursor).join("");
			const at = draft.text[draft.cursor] ?? " ";
			const after = draft.text.slice(draft.cursor + 1).join("");
			content = `${before}${theme.inverse(at)}${after}`;
		} else {
			content = draft.text.join("");
		}
		const prefixWidth = visibleWidth(prefix);
		const rows = wrapChars(content, Math.max(1, width - prefixWidth));
		const pad = " ".repeat(prefixWidth);
		return (rows.length > 0 ? rows : [""]).map((row, index) => `${index === 0 ? prefix : pad}${row}`);
	}
}
