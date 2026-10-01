import fs from "node:fs"
import path from "node:path"
import crypto from "node:crypto"
import yaml from "js-yaml"
import { AuditClient } from "./audit-client"
import { rulesConfig as defaultRulesConfig } from "./audit"
import { evaluate } from "./rules"

lintRulesFile = path.join __dirname, "lint-rules.yaml"
defaultLintRules = yaml.load fs.readFileSync lintRulesFile, "utf8"

computeContentHash = ( str ) ->
  crypto.createHash( "sha1" ).update( str ).digest "hex"

class AuditChecker

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @client = dependencies.client ? new AuditClient options
    @rules = dependencies.rulesConfig ? dependencies.rules ? defaultRulesConfig
    @lintRules = dependencies.lintRules ? defaultLintRules
    @fs = dependencies.fs ? fs

    @cachePath = if dependencies.cachePath != undefined
      dependencies.cachePath
    else if options.cachePath != undefined
      options.cachePath
    else
      path.join process.cwd(), ".genie", "coffee", "audit", "cache.json"

    @cache = dependencies.cache ? new Map()
    @loadCache()

  loadCache: ->
    return if ( @cache.size > 0 ) || ( ! @cachePath? )
    if @fs.existsSync @cachePath
      try
        raw = @fs.readFileSync @cachePath, "utf8"
        loaded = JSON.parse raw
        for k, v of loaded
          @cache.set k, v
      catch
        null

  saveCache: ->
    return if ! @cachePath?
    try
      dir = path.dirname @cachePath
      if ! @fs.existsSync dir
        @fs.mkdirSync? dir, recursive: true
      obj = Object.fromEntries @cache.entries()
      @fs.writeFileSync? @cachePath, JSON.stringify( obj, null, 2 ), "utf8"
    catch
      null

  setCache: ( key, issues ) ->
    @cache.set key, issues
    @saveCache()

  checkLintRule: ( content, filePath, rule ) ->
    lintRuleId = rule.check.lint
    lintRule = @lintRules.find ( r ) -> r.id == lintRuleId
    return [] if ! lintRule?

    ruleCode = rule.codes?[ 0 ] ? rule.id ? lintRuleId
    context =
      input: content
      source:
        path: filePath

    matches = evaluate context, [ lintRule ]
    for match in matches
      line: match.line
      code: ruleCode
      message: match.message

  check: ( content, filePath, rule ) ->
    ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
    contentHash = computeContentHash content
    cacheKey = "#{ contentHash }:#{ ruleId }"

    if @cache.has cacheKey
      return @cache.get cacheKey

    issues = if rule.check?.lint?
      @checkLintRule content, filePath, rule
    else
      result = await @client.checkRule content, filePath, rule
      result.issues ? []

    @setCache cacheKey, issues
    issues

  findViolation: ( files, onCheck ) ->
    for filePath in files
      continue if ! @fs.existsSync filePath
      content = @fs.readFileSync filePath, "utf8"
      contentHash = computeContentHash content
      for rule in @rules
        ruleTitle = rule.title ? rule.id ? rule.codes?[ 0 ]
        ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
        cacheKey = "#{ contentHash }:#{ ruleId }"
        isCached = @cache.has cacheKey
        onCheck? filePath, ruleTitle, rule, isCached
        issues = await @check content, filePath, rule
        if issues.length > 0
          return
            file: filePath
            rule: rule
            issues: issues
            issue: issues[ 0 ]
    null

  findAllViolations: ( files, onCheck ) ->
    violations = []
    for filePath in files
      continue if ! @fs.existsSync filePath
      content = @fs.readFileSync filePath, "utf8"
      contentHash = computeContentHash content
      for rule in @rules
        ruleTitle = rule.title ? rule.id ? rule.codes?[ 0 ]
        ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
        cacheKey = "#{ contentHash }:#{ ruleId }"
        isCached = @cache.has cacheKey
        onCheck? filePath, ruleTitle, rule, isCached
        issues = await @check content, filePath, rule
        for issue in issues
          violations.push
            file: filePath
            rule: rule
            issue: issue
    violations

export {
  AuditChecker
  computeContentHash
}
export default AuditChecker
