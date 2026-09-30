import { AuditSession } from "./audit-session"
import { buildAuditPrompt, parseAuditOutput } from "./audit"
import defaults from "./defaults"

class AuditClient

  constructor: ( options = {} ) ->
    @options = options
    @budget = options.max?.tokens ? defaults.audit.max.tokens
    @sessionMax =
      turns: options.session?.max?.turns ? defaults.audit.session.max.turns
      tokens: options.session?.max?.tokens ? defaults.audit.session.max.tokens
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

    shouldRecycle = ( @session.turns >= @sessionMax.turns ) || ( @session.tokens >= @sessionMax.tokens )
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
