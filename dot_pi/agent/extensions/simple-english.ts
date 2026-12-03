import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const HOOK = join(homedir(), ".agents/skills/simple-english/scripts/hook.sh");
// pi.exec gives the child no stdin, and argv fails with E2BIG on a large event, so a file carries it.
const RUN = 'sh "$1" < "$2"';
const TIMEOUT = 10_000;

// pi.exec resolves only after the child exits, and its SIGKILL comes 5 s after the timeout, so this timer bounds the wait.
function within<T>(work: Promise<T>): Promise<T | undefined> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	const expiry = new Promise<undefined>((ok) => (timer = setTimeout(ok, TIMEOUT)));
	return Promise.race([work, expiry]).finally(() => clearTimeout(timer));
}

export default function (pi: ExtensionAPI) {
	const run = async (event: object, cwd: string) => {
		const dir = await mkdtemp(join(tmpdir(), "simple-english-"));
		try {
			const file = join(dir, "event.json");
			await writeFile(file, JSON.stringify(event));
			const r = await within(pi.exec("sh", ["-c", RUN, "_", HOOK, file], { cwd, timeout: TIMEOUT }));
			if (r?.code !== 0) return {};
			const reply = JSON.parse(r.stdout);
			return reply && typeof reply === "object" ? (reply as { context?: unknown; report?: unknown }) : {};
		} catch {
			return {};
		} finally {
			await rm(dir, { recursive: true, force: true });
		}
	};

	let rules: Promise<string> | undefined;
	pi.on("before_agent_start", async (event, ctx) => {
		try {
			rules ??= run({ event: "session_start" }, ctx.cwd).then((r) => (typeof r.context === "string" ? r.context : ""));
			const text = await rules;
			if (text) return { systemPrompt: `${event.systemPrompt}\n\n${text}` };
		} catch {}
	});

	pi.on("tool_result", async (event, ctx) => {
		try {
			if (event.isError || (event.toolName !== "write" && event.toolName !== "edit")) return;
			const { path, edits } = event.input as { path?: unknown; edits?: unknown };
			if (typeof path !== "string") return;
			// pi strips a leading `@` before it opens the file; hook.sh expands `~` but knows nothing of `@`.
			const file = path.replace(/^@/, "");
			const written = { event: "file_written", cwd: ctx.cwd, file };
			// lint.sh --new-text matches one contiguous block, so texts from separate places go in one call each.
			const neutrals =
				event.toolName === "write"
					? [written]
					: Array.isArray(edits)
						? edits.map((e) => ({ ...written, new_text: String(e?.newText ?? "") }))
						: [];
			const reports: string[] = [];
			for (const neutral of neutrals) {
				const { report } = await run(neutral, ctx.cwd);
				if (typeof report === "string" && report.trim()) reports.push(report.trim());
			}
			if (reports.length) return { content: [...event.content, { type: "text" as const, text: reports.join("\n") }] };
		} catch {}
	});
}
