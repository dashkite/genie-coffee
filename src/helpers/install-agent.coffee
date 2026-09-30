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
commandExecutionPolicy: auto
---
# Audit Fix Agent

You are an expert CoffeeScript refactoring agent. Follow Dashkite guidelines,
focus strictly on refactoring the target file indicated in the prompt, run tests
via `pnpm test` after each file change, and safely remove replaced files using
`npx rm-repo-file`.

Constraints:
1. Do NOT execute `genie audit`, `genie lint`, or recursive audit/lint commands.
2. Do NOT search outside the current repository directory or explore parent directories.
3. Standard `grep` is blocked. If searching within the repository is needed, use `git grep`.
4. All necessary rule and guideline details are provided in your prompt; do not search for rule definitions.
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
  ]

  for permission in requiredPermissions
    if ! ( settings.permissions.allow.includes permission )
      settings.permissions.allow.push permission

  parentDirectory = path.dirname settingsFilePath
  fs.mkdirSync parentDirectory, recursive: true
  fs.writeFileSync settingsFilePath, ( JSON.stringify settings, null, 2 ) + "\n", "utf8"
  console.log "Updated permissions in #{ settingsFilePath }"
  settingsFilePath

installAgent = ( options = {} ) ->
  startDir = options.cwd ? process.cwd()
  projectRoot = findAncestorWithAgents startDir

  installedProfile = installAgentProfile projectRoot

  localGeminiDirectory = path.join projectRoot, ".gemini"
  localSettingsPath = path.join localGeminiDirectory, "settings.json"
  updatedLocalSettings = updateSettingsPermissions localSettingsPath

  globalSettingsPath = path.join os.homedir(), ".gemini", "antigravity-cli", "settings.json"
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
