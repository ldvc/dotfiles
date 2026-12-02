import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join } from "node:path";

const HOOK = join(homedir(), ".agents/skills/simple-english/scripts/hook.sh");
// pi.exec gives the child no stdin, and argv fails with E2BIG on a large event, so a file carries it.
const RUN = 'sh "$1" < "$2"';
const TIMEOUT = 10_000;

// Where `sh -c` execs hook.sh (dash does), its TERM trap waits for the lint, so pi.exec can outlast its timeout.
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
			return (await within(pi.exec("sh", ["-c", RUN, "_", HOOK, file], { cwd, timeout: TIMEOUT }))) ?? { code: null, stdout: "", stderr: "" };
		} finally {
			await rm(dir, { recursive: true, force: true });
		}
	};

	let rules: Promise<string> | undefined;
	pi.on("before_agent_start", async (event, ctx) => {
		try {
			rules ??= run({ hook_event_name: "SessionStart" }, ctx.cwd).then((r) => (r.code === 0 ? r.stdout.trim() : ""));
			const text = await rules;
			if (text) return { systemPrompt: `${event.systemPrompt}\n\n${text}` };
		} catch {}
	});

	pi.on("tool_result", async (event, ctx) => {
		try {
			if (event.isError || (event.toolName !== "write" && event.toolName !== "edit")) return;
			const { path, edits } = event.input as { path?: unknown; edits?: unknown };
			if (typeof path !== "string") return;
			// pi strips a leading `@` and expands `~` before it opens the file; hook.sh does neither.
			const file_path = path.replace(/^@/, "").replace(/^~(?=\/|$)/, homedir());
			const calls =
				event.toolName === "write"
					? [{ tool_name: "Write", tool_input: { file_path } }]
					: Array.isArray(edits)
						? edits.map((e) => ({ tool_name: "Edit", tool_input: { file_path, new_string: String(e?.newText ?? "") } }))
						: [];
			const reports: string[] = [];
			for (const call of calls) {
				const r = await run({ hook_event_name: "PostToolUse", cwd: ctx.cwd, ...call }, ctx.cwd);
				if (r.code === 2 && r.stderr.trim()) reports.push(r.stderr.trim());
			}
			if (reports.length) return { content: [...event.content, { type: "text" as const, text: reports.join("\n") }] };
		} catch {}
	});
}
