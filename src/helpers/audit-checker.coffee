import fs from "node:fs"
import crypto from "node:crypto"
import { AuditClient } from "./audit-client"
import { rulesConfig as defaultRulesConfig } from "./audit"

computeContentHash = ( str ) ->
  crypto.createHash( "sha1" ).update( str ).digest "hex"

class AuditChecker

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @client = dependencies.client ? new AuditClient options
    @rules = dependencies.rulesConfig ? dependencies.rules ? defaultRulesConfig
    @fs = dependencies.fs ? fs
    @cache = dependencies.cache ? new Map()

  check: ( content, filePath, rule ) ->
    ruleId = rule.id ? rule.codes?[ 0 ] ? rule.title
    contentHash = computeContentHash content
    cacheKey = "#{ contentHash }:#{ ruleId }"

    if @cache.has cacheKey
      return @cache.get cacheKey

    result = await @client.checkRule content, filePath, rule
    issues = result?.issues ? []
    @cache.set cacheKey, issues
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
