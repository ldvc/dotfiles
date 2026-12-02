import { spawn } from "node:child_process"
import { homedir } from "node:os"
import { join } from "node:path"
import type { Plugin } from "@opencode-ai/plugin"
import type { Plugin as PluginV2 } from "@opencode/plugin"

const HOOK = join(homedir(), ".agents/skills/simple-english/scripts/hook.sh")
const TIMEOUT = 10_000
const TOOLS: Record<string, string> = { write: "Write", edit: "Edit" }

type Result = { code: number | null; stdout: string; stderr: string }

function hook(event: object): Promise<Result> {
  return new Promise((resolve) => {
    // hook.sh traps TERM to remove its temp files and exits only after its lint, so the kill alone does not end the wait.
    const timer = setTimeout(() => resolve({ code: null, stdout: "", stderr: "" }), TIMEOUT)
    const done = (result: Result) => {
      clearTimeout(timer)
      resolve(result)
    }
    const child = spawn("sh", [HOOK], { shell: false, timeout: TIMEOUT })
    let stdout = ""
    let stderr = ""
    child.stdout.setEncoding("utf8").on("data", (chunk) => (stdout += chunk))
    child.stderr.setEncoding("utf8").on("data", (chunk) => (stderr += chunk))
    child.stdin.on("error", () => {})
    child.on("error", () => done({ code: null, stdout: "", stderr: "" }))
    child.on("close", (code) => done({ code, stdout, stderr }))
    child.stdin.end(JSON.stringify(event))
  })
}

let rulesText: Promise<string> | undefined
const rules = () =>
  (rulesText ??= hook({ hook_event_name: "SessionStart" }).then((r) => (r.code === 0 ? r.stdout.trim() : "")))

// V1 sends `filePath`, V2 sends `path`; both send `newString` for an edit.
async function report(tool: string, input: any, cwd: string): Promise<string> {
  const file_path = input?.path ?? input?.filePath
  if (!TOOLS[tool] || typeof file_path !== "string") return ""
  const tool_input = { file_path, new_string: String(input.newString ?? "") }
  const r = await hook({ hook_event_name: "PostToolUse", cwd, tool_name: TOOLS[tool], tool_input })
  return r.code === 2 ? r.stderr.trim() : ""
}

const server: Plugin = async ({ directory }) => ({
  "experimental.chat.system.transform": async (_input, output) => {
    try {
      const text = await rules()
      if (text) output.system.push(text)
    } catch {}
  },
  "tool.execute.after": async (input, output) => {
    try {
      const text = await report(input.tool, input.args, directory)
      if (text) output.output += `\n\n${text}`
    } catch {}
  },
})

async function sessionCwd(ctx: PluginV2.Context, sessionID: string): Promise<string> {
  try {
    const session = await ctx.session.get({ sessionID })
    const subpath = session.subpath
    return subpath ? join(session.location.directory, subpath) : session.location.directory
  } catch {
    return ctx.location.directory
  }
}

async function setup(ctx: PluginV2.Context): Promise<void> {
  await ctx.session.hook("context", async (event) => {
    try {
      const text = await rules()
      if (text) event.system.push({ type: "text", text })
    } catch {}
  })
  await ctx.tool.hook("execute.after", async (event) => {
    try {
      if (event.status !== "completed") return
      const text = await report(event.tool, event.input, await sessionCwd(ctx, event.sessionID))
      if (!text) return
      // The write tool returns only `output`, so the report has to carry it into `content`.
      const content = event.result.content ?? String(event.result.output ?? "")
      event.result = {
        ...event.result,
        content: typeof content === "string" ? `${content}\n\n${text}` : [...content, { type: "text", text }],
      }
    } catch {}
  })
}

export default { id: "simple-english", setup, server }
