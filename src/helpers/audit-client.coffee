import { AuditSession } from "./audit-session"
import { buildAuditPrompt, parseAuditOutput } from "./audit"
import defaults from "./defaults"

class AuditClient

  constructor: ( options = {} ) ->
    @options = { defaults.audit..., options... }
    @turnWatermark = @options.turnWatermark
    @tokenWatermark = @options.tokenWatermark
    @budget = @options.tokenBudget ? @options.budget ? defaults.audit.tokenBudget
    @SessionClass = options.Session ? options.SessionClass ? AuditSession
    @agent = @options.agent
    @session = null
    @turns = 0
    @tokens = 0

  evaluate: ( prompt, metadata = {} ) ->
    if ! @session?
      @session = new @SessionClass agent: @agent
      @session.start()

    res = await @session.send prompt, metadata
    tokensUsed = res.tokens ? res.usage?.total_tokens ? 0
    @tokens += tokensUsed
    @turns += 1

    shouldRecycle = ( @session.turns >= @turnWatermark ) || ( @session.tokens >= @tokenWatermark )
    if shouldRecycle
      @recycle().catch -> null

    res

  checkRule: ( input, filePath, rule ) ->
    if ! input?
      throw new Error "AuditClient.checkRule: no input provided"
    if ! filePath?
      throw new Error "AuditClient.checkRule: no filePath provided"
    if ! rule?
      throw new Error "AuditClient.checkRule: no rule provided"

    lines = input.split "\n"
    numberedLines = lines.map ( line, i ) -> "#{ i + 1 }: #{ line }"
    numberedCode = numberedLines.join "\n"
    ruleCode = rule.codes?[ 0 ] ? rule.id ? rule.title
    prompt = buildAuditPrompt numberedCode, filePath, rule

    res = await @evaluate prompt, { ruleCode: ruleCode }
    rawOutput = res.response ? ""
    issues = parseAuditOutput rawOutput, ruleCode

    issues: issues
    rawOutput: rawOutput
    usage: res.usage
    duration: res.duration

  recycle: ->
    return Promise.resolve() if ! @session?
    sessionToClose = @session
    @session = null
    await sessionToClose.close()

  close: ->
    await @recycle()

export {
  AuditClient
}
export default AuditClient
