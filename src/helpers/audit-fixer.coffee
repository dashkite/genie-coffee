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
  return false if !error?

  # 1. Structured HTTP error check
  if ( error.type?.toLowerCase() == "http" )
    status = Number error.code ? error.status
    if !isNaN status
      return ( status == 429 ) || ( status >= 500 && status <= 599 )

  # 2. Structured error code check
  code = error.code ? error.status
  if typeof code == "number"
    return ( code == 429 ) || ( code >= 500 && code <= 599 )
  if typeof code == "string"
    return code in [ "ETIMEDOUT", "ECONNRESET", "ECONNREFUSED", "ESOCKETTIMEDOUT" ]

  # 3. Fallback when error status code is directly available
  statusCode = Number error.statusCode ? error.status
  if !isNaN statusCode
    return ( statusCode == 429 ) || ( statusCode >= 500 && statusCode <= 599 )

  false

extractForensicsFromTranscript = ( content ) ->
  return null if !content?
  lines = content.trim().split "\n"
  deniedCommand = null
  stepError = null
  testFailure = null
  deniedRegexA = /permission check failed for unsandboxed "([\s\S]*?)":/
  deniedRegexB = /user denied permission to run command:\n([\s\S]*?)\n/

  for line in lines
    continue if !line.trim()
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
        ( !step.content.includes "code 0" )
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

  constructor: ( options = {} ) ->
    @options = options
    @agent = options.agent ? "audit-fix"
    @retries = options.retries ? 3
    @tokens = 0

  fix: ( filePath, rule, issues ) ->
    attempt = 0
    while attempt < @retries
      attempt++
      try
        result = await @_executeFix filePath, rule, issues
        return result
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
    return null if !conversationId?
    transcriptPath =
      path.join os.homedir(), ".gemini", "antigravity-cli",
      "brain", conversationId, ".system_generated", "logs", "transcript.jsonl"
    return null if !fs.existsSync transcriptPath

    try
      content = fs.readFileSync transcriptPath, "utf8"
      extractForensicsFromTranscript content
    catch error
      null

  _executeFix: ( filePath, rule, issues ) ->
    if process.env.GENIE_COFFEE_AUDIT?
      throw new Error "AuditFixer: Recursive invocation prevented by GENIE_COFFEE_AUDIT guard"

    fileContent = if fs.existsSync filePath
      fs.readFileSync filePath, "utf8"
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

    result = await execa "agy",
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

    if fs.existsSync filePath
      diskContent = fs.readFileSync filePath, "utf8"
      if diskContent != fileContent
        return diskContent

    fixedCode = extractFixedCode response, fileContent
    if ( fixedCode? ) && ( fixedCode != fileContent )
      fs.writeFileSync filePath, fixedCode, "utf8"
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
