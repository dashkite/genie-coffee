import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import execa from "execa"
import chalk from "chalk"
import {
  buildIssuesXml
  buildAuditFixPrompt
} from "./audit-fix"
import {
  parseAgentResponse
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
} from "./audit-response"

TRANSIENT_NETWORK_CODES = [
  "ETIMEDOUT"
  "ECONNRESET"
  "ECONNREFUSED"
  "ESOCKETTIMEDOUT"
]

DENIED_PATTERN_A =
  /permission check failed for unsandboxed "([\s\S]*?)":/
DENIED_PATTERN_B =
  /user denied permission to run command:\n([\s\S]*?)\n/

isTransientStatusCode = ( status ) ->
  numericStatus = Number status
  if isNaN numericStatus
    return false
  isServerError = ( numericStatus >= 500 ) && ( numericStatus <= 599 )
  ( numericStatus == 429 ) || isServerError

isTransientNetworkError = ( error ) ->
  code = error.code ? error.status
  ( typeof code == "string" ) && ( code in TRANSIENT_NETWORK_CODES )

isTransientHttpError = ( error ) ->
  if error.type?.toLowerCase() == "http"
    return isTransientStatusCode error.code ? error.status
  ( isTransientStatusCode error.code ) ||
    ( isTransientStatusCode error.statusCode ? error.status )

isTransientStreamError = ( error ) ->
  message = error?.message ? ( if typeof error == "string" then error else "" )
  ( message.includes "stream was interrupted" ) ||
    ( message.includes "The stream was interrupted" )

isTransientError = ( error ) ->
  ( isTransientHttpError error ) ||
    ( isTransientNetworkError error ) ||
    ( isTransientStreamError error )

extractDeniedCommand = ( errorMessage ) ->
  match = ( errorMessage.match DENIED_PATTERN_A ) ?
    ( errorMessage.match DENIED_PATTERN_B )
  match?[ 1 ]?.trim()

isCommandFailure = ( stepContent ) ->
  ( stepContent? ) &&
    ( stepContent.includes "The command exited with code" ) &&
    ( !stepContent.includes "code 0" )

parseTranscriptStep = ( line ) ->
  if !line.trim()
    return null
  try
    JSON.parse line
  catch parseError
    console.warn "Failed to parse transcript step:", parseError
    null

updateForensicsFromStep = ( forensics, step ) ->
  if step.error?
    command = extractDeniedCommand step.error
    forensics.deniedCommand = command if command?
    forensics.stepError ?= ( step.error.split "\n" )[ 0 ]
  if isCommandFailure step.content
    forensics.testFailure ?= ( step.content.slice 0, 200 ).trim()

formatForensicsResult = ( forensics ) ->
  { deniedCommand, stepError, testFailure } = forensics
  if deniedCommand?
    return { deniedCommand: deniedCommand, error: stepError }
  if stepError?
    return { error: stepError }
  if testFailure?
    return { testFailure: testFailure }
  null

extractForensicsFromTranscript = ( content ) ->
  forensics = { deniedCommand: null, stepError: null, testFailure: null }
  for line in content.trim().split "\n"
    step = parseTranscriptStep line
    updateForensicsFromStep forensics, step if step?
  formatForensicsResult forensics

calculateBackoffDelay = ( attempt ) ->
  Math.min 1000 * ( Math.pow 2, attempt ), 10000

logRetryWarning = ( attempt, errorMessage, delayMilliseconds ) ->
  message = "⚠ Fix attempt #{ attempt } encountered transient error " +
    "(#{ errorMessage }). Retrying in #{ delayMilliseconds }ms..."
  console.warn chalk.yellow message

delay = ( milliseconds ) ->
  new Promise ( resolve ) -> setTimeout resolve, milliseconds

handleTransientRetry = ( attempt, maxRetries, error ) ->
  if ( !isTransientError error ) || ( attempt >= maxRetries )
    throw error
  backoffDelay = calculateBackoffDelay attempt
  logRetryWarning attempt, error.message, backoffDelay
  await delay backoffDelay
  return

getTranscriptPath = ( conversationId ) ->
  path.join os.homedir(), ".gemini", "antigravity-cli",
    "brain", conversationId, ".system_generated", "logs", "transcript.jsonl"

readTranscriptContent = ( transcriptPath ) ->
  try
    fs.readFileSync transcriptPath, "utf8"
  catch readError
    console.warn "Failed to read transcript:", readError
    null

guardRecursion = ->
  if process.env.GENIE_COFFEE_AUDIT?
    throw new Error "AuditFixer: Recursive invocation prevented by " +
      "GENIE_COFFEE_AUDIT guard"

buildFixPrompt = ( filePath, content, rule, issues ) ->
  issuesXml = buildIssuesXml issues, filePath
  buildAuditFixPrompt filePath, content, rule, issuesXml

runFixAgent = ( agent, prompt ) ->
  agentArguments = [ "--agent", agent, "--mode", "accept-edits" ]
  commandArguments = agentArguments.concat [
    "--output-format", "json", "--print", prompt
  ]
  auditEnvironment = Object.assign {}, process.env, GENIE_COFFEE_AUDIT: "true"
  result = await execa "agy", commandArguments, env: auditEnvironment
  result?.stdout ? ""

createParsedResult = ( parsed ) ->
  conversationId: parsed.conversation_id ? null
  deniedActions: parsed.denied_actions ? []
  response: parsed.response ? ""
  tokens: parsed.usage?.total_tokens ? 0

parseFixResult = ( stdout ) ->
  try
    createParsedResult JSON.parse stdout
  catch parseError
    console.warn "Failed to parse fix result:", parseError
    { conversationId: null, deniedActions: [], response: stdout, tokens: 0 }

checkDiskChanges = ( filePath, originalContent ) ->
  diskContent = fs.readFileSync filePath, "utf8"
  if diskContent != originalContent then diskContent else null

assertNoDeniedActions = ( deniedActions ) ->
  if deniedActions.length == 0
    return
  action = deniedActions[ 0 ]
  actionName = action.display_name ? action.action ? "Command"
  throw new Error "Fixer attempted denied action: #{ actionName }. " +
    "Action was blocked by the sandbox."

assertForensicsOutput = ( forensics ) ->
  if !forensics?
    return
  if forensics.error?
    throw new Error "Fixer tool execution failed: #{ forensics.error }"
  if forensics.testFailure?
    throw new Error "Fixer reverted changes because tests failed: " +
      "#{ forensics.testFailure }"

assertChangesProduced = ( response ) ->
  cleanResponse = response.trim()
  if cleanResponse.length > 0
    throw new Error "Fixer produced no changes: #{ cleanResponse }"
  throw new Error "Fixer produced no changes on disk and emitted no code."

assertFixSucceeded = ( deniedActions, forensics, response ) ->
  if forensics?.deniedCommand?
    throw new Error "Fixer attempted denied command: " +
      "`#{ forensics.deniedCommand }`. Action was blocked by the sandbox."
  assertNoDeniedActions deniedActions
  assertForensicsOutput forensics
  assertChangesProduced response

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
        await handleTransientRetry attempt, @retries, error
    return

  _extractTranscriptForensics: ( conversationId ) ->
    content = readTranscriptContent getTranscriptPath conversationId
    if content?
      return extractForensicsFromTranscript content
    null

  _runAgentFix: ( filePath, content, rule, issues ) ->
    prompt = buildFixPrompt filePath, content, rule, issues
    parsed = parseFixResult await runFixAgent @agent, prompt
    @tokens += parsed.tokens
    parsed

  _executeFix: ( filePath, rule, issues ) ->
    guardRecursion()
    content = fs.readFileSync filePath, "utf8"
    lineCount = ( content.split "\n" ).length
    parsed = await @_runAgentFix filePath, content, rule, issues

    diskContent = checkDiskChanges filePath, content
    if diskContent?
      return diskContent

    options =
      filePath: filePath
      lineCount: lineCount

    responseResult = null
    try
      responseResult = parseAgentResponse parsed.response, options
    catch parseError
      forensics = @_extractTranscriptForensics parsed.conversationId
      if ( parsed.deniedActions?.length > 0 ) ||
         forensics?.deniedCommand? ||
         forensics?.error? ||
         forensics?.testFailure?
        assertFixSucceeded parsed.deniedActions, forensics, parsed.response
      throw parseError

    if responseResult?.type == "escalation"
      escalationError = new Error responseResult.message
      escalationError.isNeedsReview = true
      escalationError.severity = "needs-review"
      escalationError.line = responseResult.line
      throw escalationError

    if ( responseResult?.type == "fixed_code" ) && ( responseResult.code != content )
      fs.writeFileSync filePath, responseResult.code, "utf8"
      return responseResult.code

    forensics = @_extractTranscriptForensics parsed.conversationId
    assertFixSucceeded parsed.deniedActions, forensics, parsed.response

export {
  AuditFixer
  isTransientError
  extractForensicsFromTranscript
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
}
export default AuditFixer
