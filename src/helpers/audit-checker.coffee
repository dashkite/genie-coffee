import fs from "node:fs"
import { AuditClient } from "./audit-client"
import { rulesConfig as defaultRulesConfig } from "./audit"

class AuditChecker

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @client = dependencies.client ? new AuditClient options
    @rules = dependencies.rulesConfig ? dependencies.rules ? defaultRulesConfig
    @fs = dependencies.fs ? fs

  check: ( content, filePath, rule ) ->
    result = await @client.checkRule content, filePath, rule
    result?.issues ? []

  findViolation: ( files ) ->
    for filePath in files
      continue if ! @fs.existsSync filePath
      content = @fs.readFileSync filePath, "utf8"
      for rule in @rules
        issues = await @check content, filePath, rule
        if issues.length > 0
          return
            file: filePath
            rule: rule
            issue: issues[ 0 ]
    null

  findAllViolations: ( files ) ->
    violations = []
    for filePath in files
      continue if ! @fs.existsSync filePath
      content = @fs.readFileSync filePath, "utf8"
      for rule in @rules
        issues = await @check content, filePath, rule
        for issue in issues
          violations.push
            file: filePath
            rule: rule
            issue: issue
    violations

export {
  AuditChecker
}
export default AuditChecker
