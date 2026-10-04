import path from "node:path"
import fs from "node:fs/promises"
import { spawn } from "node:child_process"
import { createInterface } from "node:readline"

pathExists = ( targetPath ) ->
  try
    await fs.access targetPath
    true
  catch
    false

resolveCheckerSchemaPath = ->
  candidates = [
    path.join __dirname, "schemas", "audit-checker-response.json"
    path.join __dirname, "..", "src", "helpers",
      "schemas", "audit-checker-response.json"
  ]
  for candidate in candidates
    if await pathExists candidate
      return candidate
  throw new Error "Checker schema file not found in candidate paths"

resolveValidatedSchemaPath = ( schemaPath ) ->
  resolvedSchema = schemaPath ? await resolveCheckerSchemaPath()
  if resolvedSchema? && await pathExists resolvedSchema
    resolvedSchema
  else
    throw new Error "Schema file does not exist: #{ resolvedSchema }"

buildCommandArguments = ( agent, schemaPath ) ->
  commandArguments = [
    "--input-format", "stream-json"
    "--output-format", "stream-json"
  ]
  schema = await resolveValidatedSchemaPath schemaPath
  commandArguments.push "--json-schema", schema
  commandArguments.push "--agent", agent if agent?
  commandArguments


spawnProcess = ( agent, schemaPath ) ->
  environment = Object.assign {}, process.env,
    GENIE_COFFEE_AUDIT: "true"
  commandArguments = await buildCommandArguments agent, schemaPath
  spawn "agy", commandArguments,
    env: environment
    stdio: [ "pipe", "pipe", "pipe" ]

dispatchLineEvent = ( session, line ) ->
  event = JSON.parse line
  session._handleEvent event

handleLineError = ( session, error ) ->
  sessionError = if error instanceof Error then error else new Error error
  if session.pendingTurn?
    { reject } = session.pendingTurn
    session.pendingTurn = null
    reject sessionError
  else
    throw sessionError

parseAndHandleLine = ( session, line ) ->
  trimmed = line.trim()
  if trimmed.length == 0
    return
  try
    dispatchLineEvent session, trimmed
  catch error
    handleLineError session, error

handleProcessClose = ( session, code ) ->
  if session.pendingTurn?
    { reject } = session.pendingTurn
    session.pendingTurn = null
    message = "agy stream-json exited unexpectedly with code #{ code }"
    reject new Error message
  session.child = null
  session.readline = null

setupStreamListeners = ( session ) ->
  session.readline.on "line", ( line ) ->
    parseAndHandleLine session, line
  session.child.stderr.on "data", -> null
  session.child.on "close", ( code ) ->
    handleProcessClose session, code

formatTurnPayload = ( result, deltaTokens ) ->
  {
    response: result.response.trim()
    usage: result.usage
    duration: result.duration_seconds
    tokens: deltaTokens
  }

updateSessionMetrics = ( session, result ) ->
  currentTokens = result.usage.total_tokens
  deltaTokens = currentTokens - session.tokens
  session.tokens = currentTokens
  session.turns += 1
  session.duration += result.duration_seconds
  deltaTokens

handleResultError = ( reject, result ) ->
  errorMessage = result.error ? "Unknown agy error"
  reject new Error errorMessage

resolveResultTurn = ( session, resolve, result ) ->
  deltaTokens = updateSessionMetrics session, result
  resolve formatTurnPayload result, deltaTokens

validatePrompt = ( prompt ) ->
  if !prompt?
    throw new Error "AgentSession.send: no prompt provided"

ensureSessionReady = ( session ) ->
  if session.startPromise?
    await session.startPromise
  else if !session.child?
    await session.start()
  if session.pendingTurn?
    throw new Error "AgentSession: turn already in progress"
  return

buildUserPayload = ( prompt ) ->
  JSON.stringify {
    event: "user"
    message:
      content: prompt
  }

dispatchTurn = ( session, payload, metadata ) ->
  new Promise ( resolve, reject ) ->
    session.pendingTurn = Object.assign {}, metadata,
      resolve: resolve
      reject: reject
    session.child.stdin.write payload + "\n"

detachSessionChild = ( session ) ->
  child = session.child
  session.child = null
  session.readline = null
  session.startPromise = null
  child

terminateChildProcess = ( child ) ->
  new Promise ( resolve ) ->
    child.stdin?.end()
    timeout = setTimeout ( -> child.kill() ), 2000
    child.on "close", ->
      clearTimeout timeout
      resolve()

class AgentSession

  constructor: ( options = {} ) ->
    @options = options
    @agent = options.agent
    @schemaPath = options.schemaPath
    @child = null
    @readline = null
    @turns = 0
    @tokens = 0
    @duration = 0
    @pendingTurn = null
    @startPromise = null

  start: ->
    if @child?
      return @child
    if @startPromise?
      return @startPromise
    @startPromise = @_startSession()
    @startPromise

  _startSession: ->
    try
      @schemaPath ?= await resolveCheckerSchemaPath()
      @child = await spawnProcess @agent, @schemaPath
      @readline = createInterface input: @child.stdout
      setupStreamListeners @
      @child
    finally
      @startPromise = null

  _handleEvent: ( event ) ->
    switch event.event
      when "result"
        @_handleResultEvent event

  _handleResultEvent: ( event ) ->
    if !@pendingTurn?
      return
    { resolve, reject } = @pendingTurn
    @pendingTurn = null
    if event.result.status == "ERROR"
      handleResultError reject, event.result
    else
      resolveResultTurn @, resolve, event.result

  send: ( prompt, metadata = {} ) ->
    validatePrompt prompt
    await ensureSessionReady @
    payload = buildUserPayload prompt
    dispatchTurn @, payload, metadata

  close: ->
    if @startPromise?
      try
        await @startPromise
      catch
        null
    if !@child?
      return Promise.resolve()
    child = detachSessionChild @
    terminateChildProcess child

export {
  AgentSession
}
export default AgentSession
