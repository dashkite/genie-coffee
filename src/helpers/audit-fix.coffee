import execa from "execa"
import fs from "node:fs"
import path from "node:path"
import { checkSemanticRules } from "./audit"

auditFixSource = ( input, filePath = "source.coffee", issues = null ) ->
  if ! issues?
    issues = await checkSemanticRules input, filePath

  if ( ! issues? ) || ( issues.length == 0 )
    return input

  xmlNodes =
    for issue in issues
      """<issue task="audit" file="#{ filePath }" line="#{ issue.line }" severity="warn">
  <message>#{ issue.message }</message>
</issue>"""

  issuesXml = xmlNodes.join "\n"

  prompt = """
    [SYSTEM BACKGROUND ALIGNMENT]
    The continuous alignment loop detected the following issues on #{ filePath }:
    #{ issuesXml }

    Please fix these issues immediately. Once resolved, resume your original plan and proceed with your intended workflow (e.g., running tests).

    Original CoffeeScript source:
    #{ input }

    Refactor the CoffeeScript source code to resolve all identified issues while strictly preserving required functionality and adhering to Dashkite coding guidelines.
    Output the complete updated CoffeeScript source code enclosed in <fixed_code> and </fixed_code> tags.
    Do NOT include any conversational preamble, markdown backticks, or explanations outside the tags.
  """

  { stdout } = await execa "agy",
    [ "--dangerously-skip-permissions", "--print", prompt ],
    env:
      "GENIE_COFFEE_AUDIT": "true"

  match = stdout?.match /<fixed_code>([\s\S]*?)<\/fixed_code>/
  fixedCode = match?[ 1 ]?.trim()

  if ! fixedCode?
    fenceMatch = stdout?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
    fixedCode = fenceMatch?[ 1 ]?.trim()

  fixedCode ? input

auditFix = ( context ) ->
  { source, input } = context
  return context unless input?

  cachePath = path.join ".genie/coffee", "audit", source.path
  cachedIssues = null

  if fs.existsSync path.join ".genie/coffee", "audit"
    try
      data = JSON.parse fs.readFileSync cachePath, "utf8"
      cachedIssues = data.issues ? []
    catch
      cachedIssues = []

  if cachedIssues? && ( cachedIssues.length == 0 )
    return context

  try
    fixed = await auditFixSource input, source.path, cachedIssues
    if ( fixed? ) && ( fixed != input )
      fs.writeFileSync source.path, fixed, "utf8"
      console.log "Audit fixed #{ source.path }"
      context.input = fixed
      try
        fs.unlinkSync cachePath
      catch
        null
  catch error
    console.error "Audit fix failed for #{ source.path }: #{ error.message }"

  context

export default auditFix
export { auditFix, auditFixSource }
