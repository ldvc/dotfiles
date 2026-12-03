import { spawn } from "node:child_process"
import { homedir } from "node:os"
import { join } from "node:path"
import type { Plugin } from "@opencode-ai/plugin"
import type { Plugin as PluginV2 } from "@opencode/plugin"

const HOOK = join(homedir(), ".agents/skills/simple-english/scripts/hook.sh")
const TIMEOUT = 10_000

type Reply = { context?: unknown; report?: unknown }

function hook(event: object): Promise<Reply> {
  return new Promise((resolve) => {
    // hook.sh runs its TERM trap only between commands, so a stuck command delays its exit and this timer bounds the wait.
    const timer = setTimeout(() => resolve({}), TIMEOUT)
    const done = (reply: Reply) => {
      clearTimeout(timer)
      resolve(reply)
    }
    const child = spawn("sh", [HOOK], { shell: false, timeout: TIMEOUT, stdio: ["pipe", "pipe", "ignore"] })
    let stdout = ""
    child.stdout.setEncoding("utf8").on("data", (chunk) => (stdout += chunk))
    child.stdin.on("error", () => {})
    child.on("error", () => done({}))
    child.on("close", (code) => {
      try {
        const reply = code === 0 ? JSON.parse(stdout) : undefined
        done(reply && typeof reply === "object" ? reply : {})
      } catch {
        done({})
      }
    })
    child.stdin.end(JSON.stringify(event))
  })
}

let rulesText: Promise<string> | undefined
const rules = () =>
  (rulesText ??= hook({ event: "session_start" }).then((r) => (typeof r.context === "string" ? r.context : "")))

// V1 sends `filePath`, V2 sends `path`; both send `newString` for an edit.
async function report(tool: string, input: any, cwd: string): Promise<string> {
  const file = input?.path ?? input?.filePath
  if ((tool !== "write" && tool !== "edit") || typeof file !== "string") return ""
  const written = { event: "file_written", cwd, file }
  const r = await hook(tool === "write" ? written : { ...written, new_text: String(input.newString ?? "") })
  return typeof r.report === "string" ? r.report.trim() : ""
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
