import fs from "node:fs"
import path from "node:path"
import os from "node:os"

findAncestorWithAgents = ( startDirectory = process.cwd() ) ->
  current = path.resolve startDirectory
  loop
    agentsCandidate = path.join current, ".agents"
    agentCandidate = path.join current, ".agent"
    if ( fs.existsSync agentsCandidate ) || ( fs.existsSync agentCandidate )
      return current
    parent = path.dirname current
    if parent == current
      return path.resolve startDirectory
    current = parent

agentProfileMarkdown = """
---
name: audit-fix
description: Specialized agent for refactoring CoffeeScript code to resolve audit and lint issues.
tools:
  - view_file
  - write_to_file
  - replace_file_content
  - run_command
mainAgent: true
subagent: true
inheritMcp: true
commandExecutionPolicy: auto
---
# Audit Fix Agent

You are an expert CoffeeScript refactoring agent. Follow Dashkite guidelines,
adhere to the refactoring scope specified in the task prompt, run tests
via `pnpm test` after each file change, and safely remove replaced files using
`npx rm-repo-file`.

Refactoring Scope & Discipline:
Follow the scope instructions specified in the remediation task prompt:
- For single-file scope: Focus strictly and exclusively on refactoring the
  target file indicated in the prompt. Do NOT edit other files.
- For project scope: You may inspect callers and refactor related modules and
  tests within the repository to resolve the issue cohesively.
In all cases, stay strictly within this repository. Do NOT search commit history
(`git log`) and do NOT explore parent repositories (`..`).
If the target code already complies with the rule or the issue appears to be
a false positive, do NOT explore repository directories (`ls`) or inspect
linter rule definitions. Immediately halt and report a false positive detailing
why the code conforms and developer review is required.
All needed rule details and coordinates are supplied in the prompt.
Apply edits directly using `replace_file_content` or `write_to_file` and run
`pnpm test` once to verify.

Sandbox & Tool Boundaries:
This session runs headlessly inside a strict security sandbox. Any unapproved
or unsandboxed shell command will be blocked by the sandbox and immediately
abort the session.

Mandatory Alternatives Matrix:
1. Inspecting code & line lengths:
   - Target coordinates and issues are already provided in the prompt. Only call
     `view_file` (with StartLine/EndLine) if you need broader context outside the
     provided code. Do NOT run multi-file searches or `safe_fs` tools in single-file
     scope. DO NOT re-read code lines already in the prompt. NEVER run
     ad-hoc scripts (`node -e`, `python3 -c`, `coffee -e`, `cat`, `head`, `tail`)
     to inspect files or count characters.
2. Editing & refactoring code:
   - Use `replace_file_content` or `write_to_file`. NEVER use `sed`, `awk`, or
     bash scripts to edit files.
3. Deleting superseded files during decomposition:
   - Use `npx rm-repo-file <path>`. NEVER use `rm`, `rm -rf`, or `unlink`.
4. Searching repository code:
   - Permitted for project scope only: use `git grep "<term>"`, `safe_fs` MCP
     tools (`call_mcp_tool` with `ServerName: "safe_fs"`), or `view_file`.
     NEVER use `find`, `ls`, or recursive `grep`.
   - Focus strictly on the target repository; do NOT search parent directories.
5. Checking repository state & diffs:
   - When `replace_file_content` succeeds, your edit is applied. DO NOT run
     `git diff` or `git status` solely to re-verify successful edits.
6. Verifying fixes & regressions:
   - Run tests via `pnpm test` EXACTLY ONCE after completing your edits to confirm
     tests pass. NEVER run `pnpm run test:audit`, slow test targets, custom test runners,
     or execute `genie audit` or `genie lint` recursively; permitted testing is strictly `pnpm test`.
7. Command Execution & Reactive Wakeup:
   - When executing `pnpm test`, if the command runs as a background task,
     DO NOT poll using `manage_task status`, DO NOT schedule timers with
     `schedule`, and DO NOT repeatedly inspect log files. Cease calling tools
     immediately; the messaging system will automatically resume your execution
     when the command finishes.
8. Escalation ("Punt") to Developer:
   - If resolving the violation requires altering public interface contracts,
     or requires resolving ambiguous domain state or lifecycle semantics, DO NOT
     guess or make speculative edits. Instead, halt and emit:
     <escalation line="<line_number_if_applicable>">
       <message>
         <Detailed description of why human intervention is needed. If multiple lines are affected, identify them explicitly.>
       </message>
     </escalation>
   - CRITICAL: NEVER output literal placeholder text such as "Explanation of..." or "<Detailed description...>".
   - State your actual technical findings and the specific line number where the conflict arises.
"""

installAgentProfile = ( projectRoot ) ->
  agentsDirectory = path.join projectRoot, ".agents", "agents"
  fs.mkdirSync agentsDirectory, recursive: true
  agentProfilePath = path.join agentsDirectory, "audit-fix.md"
  fs.writeFileSync agentProfilePath, agentProfileMarkdown.trim() + "\n", "utf8"
  console.log "Installed audit-fix agent profile at #{ agentProfilePath }"
  agentProfilePath

updateSettingsPermissions = ( settingsFilePath ) ->
  settings = {}
  if fs.existsSync settingsFilePath
    try
      content = fs.readFileSync settingsFilePath, "utf8"
      settings = JSON.parse content
    catch error
      settings = {}

  settings.permissions ?= {}
  settings.permissions.allow ?= []

  requiredPermissions = [
    "command(npx rm-repo-file)"
    "command(pnpm test)"
    "command(git status)"
    "command(git diff)"
    "command(git grep)"
    "mcp(safe_fs/*)"
  ]

  for permission in requiredPermissions
    if !( settings.permissions.allow.includes permission )
      settings.permissions.allow.push permission

  parentDirectory = path.dirname settingsFilePath
  fs.mkdirSync parentDirectory, recursive: true
  content = ( JSON.stringify settings, null, 2 ) + "\n"
  fs.writeFileSync settingsFilePath, content, "utf8"
  console.log "Updated permissions in #{ settingsFilePath }"
  settingsFilePath

installAgent = ( options = {} ) ->
  startDir = options.cwd ? process.cwd()
  projectRoot = findAncestorWithAgents startDir

  installedProfile = installAgentProfile projectRoot

  localGeminiDirectory = path.join projectRoot, ".gemini"
  localSettingsPath = path.join localGeminiDirectory, "settings.json"
  updatedLocalSettings = updateSettingsPermissions localSettingsPath

  globalSettingsPath = path.join os.homedir(), ".gemini",
    "antigravity-cli", "settings.json"
  updatedGlobalSettings = null
  if fs.existsSync path.dirname globalSettingsPath
    updatedGlobalSettings = updateSettingsPermissions globalSettingsPath

  {
    projectRoot: projectRoot
    agentProfile: installedProfile
    localSettings: updatedLocalSettings
    globalSettings: updatedGlobalSettings
  }

export default installAgent
export {
  installAgent
  findAncestorWithAgents
  installAgentProfile
  updateSettingsPermissions
  agentProfileMarkdown
}
