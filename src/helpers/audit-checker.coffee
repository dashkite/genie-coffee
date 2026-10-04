import fs from "node:fs/promises"
import path from "node:path"
import yaml from "js-yaml"
import { AgentSession } from "./agent-session"
import { AuditCache, computeContentHash } from "./audit-cache"
import {
  rulesConfig as auditRules
  buildAuditPrompt
  parseAuditOutput
} from "./audit"
import { STAGE_PRIORITIES } from "./audit-fix"
import { evaluate } from "./rules"

lintRulesFile = path.join __dirname, "lint-rules.yaml"
lintRulesCache = null

loadLintRules = ->
  if lintRulesCache?
    return lintRulesCache
  raw = await fs.readFile lintRulesFile, "utf8"
  lintRulesCache = yaml.load raw
  lintRulesCache

resolveRuleTitle = ( rule ) ->
  rule.title ? rule.id ? rule.codes?[ 0 ]

resolveRuleId = ( rule ) ->
  rule.id ? rule.codes?[ 0 ] ? rule.title

findLintRule = ( lintRules, ruleId ) ->
  lintRule = lintRules.find ( rule ) -> rule.id == ruleId
  if !lintRule?
    throw new Error "Lint rule not found: #{ ruleId }"
  lintRule

buildLintContext = ( content, filePath ) ->
  input: content
  source:
    path: filePath

formatLintMatch = ( match, ruleCode ) ->
  line: match.line
  code: ruleCode
  message: match.message

formatLintMatches = ( matches, ruleCode ) ->
  matches.map ( match ) -> formatLintMatch match, ruleCode

readFileContent = ( filePath ) ->
  fs.readFile filePath, "utf8"

formatNumberedLines = ( input ) ->
  lines = input.split "\n"
  ( lines.map ( line, index ) -> "#{ index + 1 }: #{ line }" ).join "\n"

formatViolation = ( filePath, rule, issues ) ->
  file: filePath
  rule: rule
  issues: issues
  issue: issues[ 0 ]

collectRuleViolations = ( target, filePath, rule, issues ) ->
  for issue in issues
    target.push file: filePath, rule: rule, issue: issue
  return

formatAuditPrompt = ( content, filePath, rule ) ->
  numberedCode = formatNumberedLines content
  buildAuditPrompt numberedCode, filePath, rule

parseAgentResponse = ( response, ruleCode ) ->
  rawOutput = response.response ? ""
  parseAuditOutput rawOutput, ruleCode

ORDERED_STAGES = [ "syntactic", "structural", "contract", "semantic" ]

getRuleStagePriority = ( rule ) ->
  stage = rule?.stage ? "syntactic"
  STAGE_PRIORITIES[ stage ] ? 99

sortRulesByStage = ( rules ) ->
  ( rules.slice() ).sort ( a, b ) ->
    ( getRuleStagePriority a ) - ( getRuleStagePriority b )

groupRulesByStage = ( rules ) ->
  byStage = new Map()
  for stage in ORDERED_STAGES
    byStage.set stage, []
  for rule in rules
    stage = rule?.stage ? "syntactic"
    if !byStage.has stage
      byStage.set stage, []
    ( byStage.get stage ).push rule
  byStage

class AuditChecker

  constructor: ( options = {} ) ->
    @options = options
    @agent = options.agent ? "audit-rule"
    rawRules = options.rules ? auditRules
    @rules = sortRulesByStage rawRules
    @rulesByStage = groupRulesByStage @rules
    @lintRules = options.lintRules ? lintRulesCache
    @cache = options.cache ? new AuditCache options
    @session = null
    @tokens = 0
    @sessionTokens = 0
    @sessionTurns = 0

  recycle: ->
    await @session?.close()
    @session = new AgentSession agent: @agent
    @session.start()
    @sessionTurns = 0
    @sessionTokens = 0

  close: ->
    await @session?.close()
    @session = null

  ensureSession: ->
    if !@session?
      @recycle()

  recordUsage: ( response ) ->
    tokensUsed = response.tokens ? response.usage?.total_tokens ? 0
    @tokens += tokensUsed
    @sessionTokens += tokensUsed
    @sessionTurns += 1

  checkLintRule: ( content, filePath, rule ) ->
    lintRules = @lintRules ? lintRulesCache
    lintRule = findLintRule lintRules, rule.check.lint
    ruleCode = resolveRuleId rule
    context = buildLintContext content, filePath
    matches = evaluate context, [ lintRule ]
    formatLintMatches matches, ruleCode

  evaluateRuleWithAgent: ( content, filePath, rule ) ->
    await @ensureSession()
    ruleCode = resolveRuleId rule
    prompt = formatAuditPrompt content, filePath, rule
    response = await @session.send prompt, { ruleCode: ruleCode }
    @recordUsage response
    parseAgentResponse response, ruleCode

  executeRule: ( content, filePath, rule ) ->
    if rule.check?.lint?
      @checkLintRule content, filePath, rule
    else
      @evaluateRuleWithAgent content, filePath, rule

  ensureReady: ->
    await @cache.load()
    if !@lintRules?
      @lintRules = await loadLintRules()

  getCached: ( hash, ruleId ) ->
    if @cache.has hash, ruleId
      return @cache.get hash, ruleId
    null

  executeAndCache: ( content, filePath, rule, hash, ruleId ) ->
    issues = await @executeRule content, filePath, rule
    await @cache.set hash, ruleId, issues
    issues

  check: ( content, filePath, rule ) ->
    await @ensureReady()
    hash = computeContentHash content
    ruleId = resolveRuleId rule
    cached = @getCached hash, ruleId
    if cached?
      return cached
    @executeAndCache content, filePath, rule, hash, ruleId

  checkFileRule: ( filePath, content, hash, rule, onCheck ) ->
    await @cache.load()
    ruleId = resolveRuleId rule
    isCached = @cache.has hash, ruleId
    onCheck? filePath, ( resolveRuleTitle rule ), rule, isCached
    @check content, filePath, rule

  findFileViolationForRules: ( filePath, rules, onCheck ) ->
    await @recycle() if @session?
    content = await readFileContent filePath
    hash = computeContentHash content
    for rule in rules
      issues = await @checkFileRule filePath, content, hash, rule, onCheck
      if issues.length > 0
        return formatViolation filePath, rule, issues
    null

  findFileViolation: ( filePath, onCheck ) ->
    @findFileViolationForRules filePath, @rules, onCheck

  findViolationForRules: ( files, rules, onCheck ) ->
    for filePath in files
      violation = await @findFileViolationForRules filePath, rules, onCheck
      if violation?
        return violation
    null

  findViolation: ( files, onCheck ) ->
    for stage in ORDERED_STAGES
      stageRules = @rulesByStage.get stage
      continue if !stageRules? || stageRules.length == 0
      violation = await @findViolationForRules files, stageRules, onCheck
      if violation?
        return violation
    for [ stage, stageRules ] from @rulesByStage
      continue if stage in ORDERED_STAGES
      continue if !stageRules? || stageRules.length == 0
      violation = await @findViolationForRules files, stageRules, onCheck
      if violation?
        return violation
    null

  findFileViolations: ( filePath, onCheck ) ->
    await @recycle() if @session?
    content = await readFileContent filePath
    hash = computeContentHash content
    violations = []
    for rule in @rules
      issues = await @checkFileRule filePath, content, hash, rule, onCheck
      collectRuleViolations violations, filePath, rule, issues
    violations

  findAllViolations: ( files, onCheck ) ->
    violations = []
    for filePath in files
      fileViolations = await @findFileViolations filePath, onCheck
      violations = violations.concat fileViolations
    violations

export {
  AuditChecker
  computeContentHash
  sortRulesByStage
  groupRulesByStage
  ORDERED_STAGES
}
export default AuditChecker
