import fs from "node:fs/promises"
import fsSync from "node:fs"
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
import { getRepoStateHash } from "./repo-state"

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
DENIED_PATTERN_MCP_A =
  /permission check failed for mcp "([^"]+)":/
DENIED_PATTERN_MCP_B =
  /user denied permission for mcp\(([^)]+)\)/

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
  error?.code == "ERR_STREAM_INTERRUPTED"

isTransientError = ( error ) ->
  if !error? || typeof error != "object"
    return false
  ( isTransientHttpError error ) ||
    ( isTransientNetworkError error ) ||
    ( isTransientStreamError error )

cleanString = ( text ) ->
  if !text? || typeof text != "string"
    return null
  clean = text.trim()
  while (
    ( ( clean.startsWith "\"" ) && ( clean.endsWith "\"" ) ) ||
    ( ( clean.startsWith "'" ) && ( clean.endsWith "'" ) )
  ) && ( clean.length >= 2 )
    clean = ( clean.slice 1, -1 ).trim()
  clean

cleanCommandString = cleanString

cleanMcpToolName = ( mcpTool ) ->
  if !mcpTool? || typeof mcpTool != "string"
    return null
  clean = cleanString mcpTool
  parts = clean.split "/"
  cleanedParts = for part in parts
    cleanString part
  cleanedParts.join "/"

extractCommandFromToolCalls = ( toolCalls ) ->
  if !toolCalls? || !Array.isArray toolCalls
    return null
  for call in toolCalls
    if call.name == "run_command"
      commandLine = call.args?.CommandLine
      cleaned = cleanCommandString commandLine
      if cleaned?
        return cleaned
  null

extractMcpToolFromToolCalls = ( toolCalls ) ->
  if !toolCalls? || !Array.isArray toolCalls
    return null
  for call in toolCalls
    if call.name == "call_mcp_tool"
      server = cleanString call.args?.ServerName
      tool = cleanString call.args?.ToolName
      if server? && tool?
        return cleanMcpToolName "#{ server }/#{ tool }"
    else if call.name?.startsWith "mcp_"
      return cleanMcpToolName call.name
  null

extractDeniedCommand = ( errorMessage ) ->
  match = ( errorMessage.match DENIED_PATTERN_A ) ?
    ( errorMessage.match DENIED_PATTERN_B )
  cleanCommandString match?[ 1 ]

extractDeniedMcpTool = ( errorMessage ) ->
  match = ( errorMessage.match DENIED_PATTERN_MCP_A ) ?
    ( errorMessage.match DENIED_PATTERN_MCP_B )
  cleanMcpToolName match?[ 1 ]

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
    mcpTool = extractDeniedMcpTool step.error
    forensics.deniedMcpTool = mcpTool if mcpTool?
    forensics.stepError ?= ( step.error.split "\n" )[ 0 ]
  if isCommandFailure step.content
    forensics.testFailure ?= ( step.content.slice 0, 200 ).trim()
  if step.tool_calls?
    toolCommand = extractCommandFromToolCalls step.tool_calls
    forensics.lastAttemptedCommand = toolCommand if toolCommand?
    mcpTool = extractMcpToolFromToolCalls step.tool_calls
    forensics.lastAttemptedMcpTool = mcpTool if mcpTool?

formatForensicsResult = ( forensics ) ->
  {
    deniedCommand
    deniedMcpTool
    lastAttemptedCommand
    lastAttemptedMcpTool
    stepError
    testFailure
  } = forensics
  result = {}
  result.deniedCommand = deniedCommand if deniedCommand?
  result.deniedMcpTool = deniedMcpTool if deniedMcpTool?
  result.lastAttemptedCommand = lastAttemptedCommand if lastAttemptedCommand?
  result.lastAttemptedMcpTool = lastAttemptedMcpTool if lastAttemptedMcpTool?
  result.error = stepError if stepError?
  result.testFailure = testFailure if testFailure?
  if ( Object.keys result ).length > 0 then result else null

extractForensicsFromTranscript = ( content ) ->
  forensics =
    deniedCommand: null
    deniedMcpTool: null
    lastAttemptedCommand: null
    lastAttemptedMcpTool: null
    stepError: null
    testFailure: null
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

isEscalationError = ( error ) ->
  Boolean error?.isNeedsReview || ( error?.severity == "needs-review" )

handleFixRetry = ( attempt, maxRetries, error ) ->
  if ( isEscalationError error ) || ( attempt >= maxRetries )
    throw error
  backoffDelay = calculateBackoffDelay attempt
  if isTransientError error
    logRetryWarning attempt, error.message, backoffDelay
  else
    message = "⚠ Fix attempt #{ attempt } failed " +
      "(#{ error.message }). Retrying in #{ backoffDelay }ms..."
    console.warn chalk.yellow message
  await delay backoffDelay
  return

handleTransientRetry = handleFixRetry

getTranscriptPath = ( conversationId ) ->
  path.join os.homedir(), ".gemini", "antigravity-cli",
    "brain", conversationId, ".system_generated", "logs", "transcript.jsonl"

readTranscriptContent = ( transcriptPath ) ->
  try
    fs.readFile transcriptPath, "utf8"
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

resolveFixerSchemaPath = ->
  candidates = [
    path.join __dirname, "schemas", "audit-fix-response.json"
    path.join __dirname, "..", "src", "helpers",
      "schemas", "audit-fix-response.json"
  ]
  for candidate in candidates
    if fsSync.existsSync candidate
      return candidate
  candidates[ 0 ]

formatAgentArguments = (
  agent,
  prompt,
  schemaPath = resolveFixerSchemaPath()
) ->
  args = [
    "--agent", agent
    "--mode", "accept-edits"
    "--output-format", "json"
  ]
  if schemaPath? && fsSync.existsSync schemaPath
    args.push "--json-schema", schemaPath
  args.push "--print", prompt
  args

isStreamInterruptedMessage = ( text ) ->
  if !text? || typeof text != "string"
    return false
  ( text.includes "stream was interrupted" ) ||
    ( text.includes "The stream was interrupted" )

createStreamInterruptedError = ->
  streamError = new Error "Subprocess stream was interrupted"
  streamError.code = "ERR_STREAM_INTERRUPTED"
  streamError

formatProcessErrorOutput = ( processError ) ->
  "#{ processError.stderr ? "" }
    #{ processError.stdout ? "" }
    #{ processError.message ? "" }"

handleProcessError = ( processError ) ->
  output = formatProcessErrorOutput processError
  if isStreamInterruptedMessage output
    throw createStreamInterruptedError()
  throw processError

buildAuditEnvironment = ->
  Object.assign {}, process.env, GENIE_COFFEE_AUDIT: "true"

executeAgentProcess = ( commandArguments ) ->
  try
    result = await execa "agy", commandArguments, env: buildAuditEnvironment()
    result?.stdout ? ""
  catch processError
    handleProcessError processError

runFixAgent = ( agent, prompt ) ->
  commandArguments = formatAgentArguments agent, prompt
  executeAgentProcess commandArguments

createParsedResult = ( parsed ) ->
  conversationId: parsed.conversation_id ? null
  deniedActions: parsed.denied_actions ? []
  response: parsed.response ? ""
  tokens: parsed.usage?.total_tokens ? 0

createFallbackResult = ( stdout ) ->
  { conversationId: null, deniedActions: [], response: stdout, tokens: 0 }

recoverParseFixError = ( stdout, parseError ) ->
  trimmed = stdout?.trim() ? ""
  if isStreamInterruptedMessage trimmed
    throw createStreamInterruptedError()
  console.warn "Failed to parse fix result:", parseError
  createFallbackResult stdout

parseFixResult = ( stdout ) ->
  try
    createParsedResult JSON.parse stdout
  catch parseError
    recoverParseFixError stdout, parseError

checkDiskChanges = ( filePath, originalContent ) ->
  diskContent = await fs.readFile filePath, "utf8"
  if diskContent != originalContent then diskContent else null

checkRepoStateChanged = ( initialRepoHash ) ->
  if !initialRepoHash?
    return false
  try
    currentHash = getRepoStateHash()
    currentHash != initialRepoHash
  catch
    false

resolveDeniedCommand = ( action, forensics ) ->
  forensics?.deniedCommand ? forensics?.lastAttemptedCommand ?
    cleanCommandString action.command ? action.args?.CommandLine

resolveDeniedMcpTool = ( action, forensics ) ->
  toolCall = if action.action == "call_mcp_tool"
    server = cleanString action.args?.ServerName
    tool = cleanString action.args?.ToolName
    if server? && tool?
      cleanMcpToolName "#{ server }/#{ tool }"
    else
      null
  else
    null
  raw = forensics?.deniedMcpTool ? forensics?.lastAttemptedMcpTool ?
    action.mcp ? action.tool ? toolCall
  cleanMcpToolName raw

formatDeniedActionMessage = ( action, deniedCommand, deniedMcpTool ) ->
  if deniedMcpTool?
    return "Fixer attempted denied MCP tool: `#{ deniedMcpTool }`. " +
      "Action was blocked by the sandbox."
  if deniedCommand?
    return "Fixer attempted denied command: `#{ deniedCommand }`. " +
      "Action was blocked by the sandbox."
  actionName = action.display_name ? action.action ? "Command"
  "Fixer attempted denied action: #{ actionName }. " +
    "Action was blocked by the sandbox."

assertNoDeniedActions = ( deniedActions, forensics ) ->
  if deniedActions.length == 0
    return
  action = deniedActions[ 0 ]
  deniedCommand = resolveDeniedCommand action, forensics
  deniedMcpTool = resolveDeniedMcpTool action, forensics
  throw new Error formatDeniedActionMessage action, deniedCommand, deniedMcpTool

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
  if forensics?.deniedMcpTool?
    throw new Error "Fixer attempted denied MCP tool: " +
      "`#{ forensics.deniedMcpTool }`. Action was blocked by the sandbox."
  if forensics?.deniedCommand?
    throw new Error "Fixer attempted denied command: " +
      "`#{ forensics.deniedCommand }`. Action was blocked by the sandbox."
  assertNoDeniedActions deniedActions, forensics
  assertForensicsOutput forensics
  assertChangesProduced response

handleResponseParseError = ( parsed, forensics, parseError ) ->
  hasFailure = ( parsed.deniedActions?.length > 0 ) ||
    forensics?.deniedMcpTool? ||
    forensics?.deniedCommand? ||
    forensics?.error? ||
    forensics?.testFailure?
  if hasFailure
    assertFixSucceeded parsed.deniedActions, forensics, parsed.response
  throw parseError

assertNotEscalation = ( responseResult ) ->
  if responseResult?.type == "escalation"
    escalationError = new Error responseResult.message
    escalationError.isNeedsReview = true
    escalationError.severity = "needs-review"
    escalationError.line = responseResult.line
    throw escalationError
  return

isFalsePositive = ( result ) ->
  ( result?.type == "false-positive" ) ||
    ( result?.status == "false-positive" )

applyFixedCode = ( filePath, originalContent, responseResult ) ->
  if ( responseResult?.type == "fixed_code" ) &&
     ( responseResult.code != originalContent )
    await fs.writeFile filePath, responseResult.code, "utf8"
    return responseResult.code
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
        await handleTransientRetry attempt, @retries, error
    return

  _extractTranscriptForensics: ( conversationId ) ->
    content = await readTranscriptContent getTranscriptPath conversationId
    if content?
      return extractForensicsFromTranscript content
    null

  _runAgentFix: ( filePath, content, rule, issues ) ->
    prompt = buildFixPrompt filePath, content, rule, issues
    parsed = parseFixResult await runFixAgent @agent, prompt
    @tokens += parsed.tokens
    parsed

  _assertFixSucceeded: ( parsed ) ->
    forensics = await @_extractTranscriptForensics parsed.conversationId
    assertFixSucceeded parsed.deniedActions, forensics, parsed.response

  _parseResponse: ( parsed, filePath, lineCount ) ->
    options = filePath: filePath, lineCount: lineCount
    try
      parseAgentResponse parsed.response, options
    catch parseError
      forensics = await @_extractTranscriptForensics parsed.conversationId
      handleResponseParseError parsed, forensics, parseError

  _applyFixResponse: ( filePath, content, parsed ) ->
    lineCount = ( content.split "\n" ).length
    result = await @_parseResponse parsed, filePath, lineCount
    assertNotEscalation result
    if isFalsePositive result
      return result
    fixedCode = await applyFixedCode filePath, content, result
    if fixedCode?
      return fixedCode
    @_assertFixSucceeded parsed

  _executeFix: ( filePath, rule, issues ) ->
    guardRecursion()
    initialRepoHash = try getRepoStateHash() catch then null
    content = await fs.readFile filePath, "utf8"
    parsed = await @_runAgentFix filePath, content, rule, issues
    lineCount = ( content.split "\n" ).length
    responseResult = null
    try
      responseResult = await @_parseResponse parsed, filePath, lineCount
    catch parseError
      responseResult = null

    if responseResult?
      assertNotEscalation responseResult
      if isFalsePositive responseResult
        return responseResult

    diskContent = await checkDiskChanges filePath, content
    if diskContent?
      return diskContent

    if checkRepoStateChanged initialRepoHash
      return status: "fixed", modifiedRepo: true

    @_applyFixResponse filePath, content, parsed

export {
  AuditFixer
  isTransientError
  extractForensicsFromTranscript
  assertNoDeniedActions
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
  parseFixResult
  isStreamInterruptedMessage
  resolveFixerSchemaPath
  formatAgentArguments
  checkDiskChanges
  checkRepoStateChanged
  cleanString
  cleanMcpToolName
  handleFixRetry
  handleTransientRetry
}
export default AuditFixer
