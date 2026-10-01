import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import execa from "execa"
import chalk from "chalk"
import {
  buildIssuesXml
  buildAuditFixPrompt
  extractFixedCode
} from "./audit-fix"

isTransientError = ( error ) ->
  msg = ( error?.message ? "" ).toLowerCase()
  ( msg.includes "429" ) ||
  ( msg.includes "rate limit" ) ||
  ( msg.includes "quota" ) ||
  ( msg.includes "503" ) ||
  ( msg.includes "unavailable" ) ||
  ( msg.includes "overloaded" ) ||
  ( msg.includes "etimedout" ) ||
  ( msg.includes "econnreset" ) ||
  ( msg.includes "socket hang up" ) ||
  ( msg.includes "temporary" )

extractForensicsFromTranscript = ( content ) ->
  return null if ! content?
  lines = content.trim().split "\n"
  deniedCommand = null
  stepError = null
  testFailure = null
  deniedRegexA = /permission check failed for unsandboxed "([\s\S]*?)":/
  deniedRegexB = /user denied permission to run command:\n([\s\S]*?)\n/

  for line in lines
    continue if ! line.trim()
    try
      step = JSON.parse line
      if step.error?
        cmdMatch = ( step.error.match deniedRegexA ) ?
          ( step.error.match deniedRegexB )
        if cmdMatch?
          deniedCommand = cmdMatch[ 1 ].trim()
        stepError ?= step.error.split( "\n" )[ 0 ]

      isCmdFailure = ( step.content? ) &&
        ( step.content.includes "The command exited with code" ) &&
        ( ! step.content.includes "code 0" )
      if isCmdFailure
        testFailure ?= step.content.slice( 0, 200 ).trim()
    catch parseErr
      continue

  if deniedCommand?
    return { deniedCommand: deniedCommand, error: stepError }
  if stepError?
    return { error: stepError }
  if testFailure?
    return { testFailure: testFailure }
  null

class AuditFixer

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @agent = options.agent ? "audit-fix"
    @retries = options.retries ? 3
    @fs = dependencies.fs ? fs
    @exec = dependencies.exec ? execa
    @homedir = dependencies.homedir ? os.homedir()
    @tokens = 0

  fix: ( filePath, rule, issues ) ->
    attempt = 0
    while attempt < @retries
      attempt++
      try
        return await @_executeFix filePath, rule, issues
      catch error
        if ( isTransientError error ) && ( attempt < @retries )
          backoffMs = Math.min 1000 * Math.pow( 2, attempt ), 10000
          warnMsg = "⚠ Fix attempt #{ attempt } encountered transient error " +
            "(#{ error.message }). Retrying in #{ backoffMs }ms..."
          console.warn chalk.yellow warnMsg
          await new Promise ( resolve ) -> setTimeout resolve, backoffMs
        else
          throw error

  _extractTranscriptForensics: ( conversationId ) ->
    return null if ! conversationId?
    transcriptPath = path.join @homedir, ".gemini", "antigravity-cli",
      "brain", conversationId, ".system_generated", "logs", "transcript.jsonl"
    return null if ! @fs.existsSync transcriptPath

    try
      content = @fs.readFileSync transcriptPath, "utf8"
      extractForensicsFromTranscript content
    catch error
      null

  _executeFix: ( filePath, rule, issues ) ->
    fileContent = if @fs.existsSync filePath
      @fs.readFileSync filePath, "utf8"
    else
      ""
    issueList = if Array.isArray issues
      issues
    else if issues?.issues?
      issues.issues
    else if issues?
      [ issues ]
    else
      []

    issuesXml = buildIssuesXml issueList, filePath
    prompt = buildAuditFixPrompt filePath, fileContent, rule, issuesXml

    result = await @exec "agy",
      [
        "--agent", @agent
        "--mode", "accept-edits"
        "--output-format", "json"
        "--print", prompt
      ],
      env:
        Object.assign {}, process.env,
          GENIE_COFFEE_AUDIT: "true"

    stdout = result?.stdout ? ""
    conversationId = null
    deniedActions = []
    response = stdout

    try
      parsed = JSON.parse stdout
      conversationId = parsed.conversation_id
      deniedActions = parsed.denied_actions ? []
      response = parsed.response ? ""
      if parsed.usage?.total_tokens?
        @tokens += parsed.usage.total_tokens
    catch parseError
      response = stdout

    if @fs.existsSync filePath
      diskContent = @fs.readFileSync filePath, "utf8"
      if diskContent != fileContent
        return diskContent

    fixedCode = extractFixedCode response, fileContent
    if ( fixedCode? ) && ( fixedCode != fileContent )
      @fs.writeFileSync filePath, fixedCode, "utf8"
      return fixedCode

    forensics = @_extractTranscriptForensics conversationId

    if forensics?.deniedCommand?
      msg = "Fixer attempted denied command: `#{ forensics.deniedCommand }`. " +
        "Action was blocked by the sandbox."
      throw new Error msg

    if deniedActions.length > 0
      action = deniedActions[ 0 ]
      actionName = action.display_name ? action.action ? "Command"
      throw new Error "Fixer attempted denied action: #{ actionName }. Action was blocked by the sandbox."

    if forensics?.error?
      throw new Error "Fixer tool execution failed: #{ forensics.error }"

    if forensics?.testFailure?
      throw new Error "Fixer reverted changes because tests failed: #{ forensics.testFailure }"

    cleanResponse = response.trim()
    if cleanResponse.length > 0
      throw new Error "Fixer produced no changes: #{ cleanResponse }"

    throw new Error "Fixer produced no changes on disk and emitted no code."

export {
  AuditFixer
  isTransientError
  extractForensicsFromTranscript
}
export default AuditFixer
