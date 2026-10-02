import yaml from "js-yaml"
import fs from "node:fs"
import path from "node:path"
import { fix as applyFixes } from "./rules"

rulesFile = path.join __dirname, "lint-rules.yaml"
rulesConfig = yaml.load fs.readFileSync rulesFile, "utf8"

fix = ( context ) ->
  { source, input } = context
  return context if !input?
  activeCodes = null
  if source?.path?
    cachePath = path.join ".genie/coffee", "lint", "#{ source.path }.json"
    if fs.existsSync cachePath
      try
        data = JSON.parse fs.readFileSync cachePath, "utf8"
        fileIssues = data.issues ? []
        return context if fileIssues.length == 0
        activeCodes = new Set(fileIssues.map (i) -> i.code)
      catch
        null
  
  result = applyFixes context, rulesConfig, activeCodes
  if result.changed
    fs.writeFileSync source.path, result.output, "utf8"
    console.log "Fixed #{ source.path }"
    context.input = result.output

    if cachePath? && fs.existsSync cachePath
      try
        fs.writeFileSync cachePath, JSON.stringify( issues: result.issues ? [] ), "utf8"
      catch
        null

  context.issues = result.issues ? []
  context

export default fix
export { fix }
