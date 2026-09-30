import fs from "node:fs"
import execa from "execa"
import {
  formatIssueNode
  buildAuditFixPrompt
  extractFixedCode
} from "./audit-fix"

class AuditFixer

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @agent = options.agent ? "audit-fix"
    @fs = dependencies.fs ? fs
    @exec = dependencies.exec ? execa

  fix: ( filePath, rule, issue ) ->
    fileContent = if @fs.existsSync filePath then @fs.readFileSync filePath, "utf8" else ""
    issuesXml = formatIssueNode issue, filePath
    prompt = buildAuditFixPrompt filePath, fileContent, rule, issuesXml

    { stdout } = await @exec "agy",
      [
        "--agent", @agent
        "--mode", "accept-edits"
        "--print", prompt
      ],
      env:
        Object.assign {}, process.env,
          GENIE_COFFEE_AUDIT: "true"

    if @fs.existsSync filePath
      diskContent = @fs.readFileSync filePath, "utf8"
      if diskContent == fileContent
        fixedCode = extractFixedCode stdout, fileContent
        if ( fixedCode? ) && ( fixedCode != fileContent )
          @fs.writeFileSync filePath, fixedCode, "utf8"

export {
  AuditFixer
}
export default AuditFixer
