import CoffeeScript from "coffeescript"
import Conditions from "./conditions"
import Actions from "./actions"

prepareContext = ( context ) ->
  context.input ?= ""
  context.lines ?= context.input.split "\n"

  try
    context.tokens ?= CoffeeScript.tokens context.input
  catch
    context.tokens = []

  try
    context.ast ?= CoffeeScript.nodes context.input
  catch
    context.ast = null

  context

evaluate = ( context, rulesConfig ) ->
  ctx = prepareContext context
  issues = []

  for rule in rulesConfig
    continue unless rule.condition?
    
    conditionEntries = Object.entries rule.condition
    continue if conditionEntries.length == 0
    [ condName, condParams ] = conditionEntries[ 0 ]

    condFn = Conditions[ condName ]
    unless condFn?
      throw new Error "Unknown condition behavior '#{ condName }' in rule '#{ rule.id }'"

    matches = condFn ctx, condParams
    for match in matches
      match.ruleId = rule.id
      issues.push
        code: rule.id
        severity: rule.severity
        message: rule.message
        line: match.line
        column: match.column
        range: match.range
        value: match.value
        match: match
        rule: rule

  issues

resolveAndApplyEdits = ( input, allEdits, sourcePath = "input" ) ->
  return { output: input, changed: false, appliedEdits: [], conflicts: [] } if allEdits.length == 0

  # 1. Sort ascending by start offset
  allEdits.sort ( a, b ) -> a.range[ 0 ] - b.range[ 0 ]

  # 2. Filter non-conflicting edits
  acceptedEdits = []
  conflicts = []
  lastEnd = 0

  for edit in allEdits
    if edit.range[ 0 ] >= lastEnd
      acceptedEdits.push edit
      lastEnd = edit.range[ 1 ]
    else
      conflicts.push edit
      console.warn "  ⚠ Fix conflict in #{ sourcePath }: rule '#{ edit.ruleId }' [#{ edit.range[ 0 ] }, #{ edit.range[ 1 ] }) overlaps with previous edit. Deferring '#{ edit.ruleId }'."

  if acceptedEdits.length == 0
    return { output: input, changed: false, appliedEdits: [], conflicts }

  # 3. Sort descending by start offset for safe right-to-left splicing
  acceptedEdits.sort ( a, b ) -> b.range[ 0 ] - a.range[ 0 ]

  output = input
  for edit in acceptedEdits
    output = output.slice( 0, edit.range[ 0 ] ) + edit.text + output.slice( edit.range[ 1 ] )

  {
    output
    changed: true
    appliedEdits: acceptedEdits
    conflicts
  }

fix = ( context, rulesConfig, activeCodes = null, maxPasses = 5 ) ->
  sourcePath = context.source?.path ? "input"
  currentInput = context.input ? ""
  anyChanged = false
  allAppliedEdits = []
  lastConflicts = []
  pass = 0

  while pass < maxPasses
    pass++
    currentContext = prepareContext {
      source: context.source
      input: currentInput
    }

    issues = evaluate currentContext, rulesConfig
    if activeCodes?
      issues = issues.filter ( issue ) -> activeCodes.has issue.code

    allEdits = []
    for issue in issues
      continue unless issue.rule?.action?
      
      actionEntries = Object.entries issue.rule.action
      continue if actionEntries.length == 0
      [ actionName, actionParams ] = actionEntries[ 0 ]

      actionFn = Actions[ actionName ]
      unless actionFn?
        throw new Error "Unknown action behavior '#{ actionName }' in rule '#{ issue.rule.id }'"

      edit = actionFn issue.match, actionParams, currentContext
      if edit?
        edit.ruleId ?= issue.code
        allEdits.push edit

    break if allEdits.length == 0

    result = resolveAndApplyEdits currentInput, allEdits, sourcePath
    break unless result.changed

    anyChanged = true
    currentInput = result.output
    allAppliedEdits = allAppliedEdits.concat result.appliedEdits
    lastConflicts = result.conflicts

  # Final pass: re-evaluate lint issues on the converged text so line numbers are 100% accurate
  finalContext = prepareContext {
    source: context.source
    input: currentInput
  }
  finalIssues = evaluate finalContext, rulesConfig

  {
    output: currentInput
    changed: anyChanged
    appliedEdits: allAppliedEdits
    conflicts: lastConflicts
    issues: finalIssues
    passes: pass
  }

export { evaluate, fix, resolveAndApplyEdits, prepareContext }
