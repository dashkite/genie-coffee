import fs from "node:fs"
import execa from "execa"
import chalk from "chalk"
import {
  formatIssueNode
  buildAuditFixPrompt
  extractFixedCode
} from "./audit-fix"

isTransientError = ( error ) ->
  msg = ( error?.message ? "" ).toLowerCase()
  ( msg.includes "429" ) ||
  ( msg.includes "rate limit" ) ||
  ( msg.includes "quota" ) ||
  ( msg.includes "503" ) ||
  ( msg.includes "unavailable" ) ||
  ( msg.includes "overloaded" ) ||
  ( msg.includes "etimedout" ) ||
  ( msg.includes "econnreset" ) ||
  ( msg.includes "socket hang up" ) ||
  ( msg.includes "temporary" )

class AuditFixer

  constructor: ( options = {}, dependencies = {} ) ->
    @options = options
    @agent = options.agent ? "audit-fix"
    @retries = options.retries ? 3
    @fs = dependencies.fs ? fs
    @exec = dependencies.exec ? execa

  fix: ( filePath, rule, issue ) ->
    attempt = 0
    while attempt < @retries
      attempt++
      try
        return await @_executeFix filePath, rule, issue
      catch error
        if ( isTransientError error ) && ( attempt < @retries )
          backoffMs = Math.min 1000 * Math.pow( 2, attempt ), 10000
          console.warn chalk.yellow "⚠ Fix attempt #{ attempt } encountered transient error (#{ error.message }). Retrying in #{ backoffMs }ms..."
          await new Promise ( resolve ) -> setTimeout resolve, backoffMs
        else
          throw error

  _executeFix: ( filePath, rule, issue ) ->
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
  isTransientError
}
export default AuditFixer
