import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs/promises"
import os from "node:os"
import path from "node:path"
import { report, formatPretty, formatXml, isPretty, escapeXml } from "../src/helpers/report"
import cached from "../src/helpers/cached"
import lint from "../src/helpers/lint"
import {
  buildIssuesXml
  auditGuidelineByCode
  groupIssuesByRule
  findRuleForIssue
  validateRuleContract
  VALID_STAGES
  VALID_SCOPES
  STAGE_PRIORITIES
} from "../src/helpers/audit-fix"
import { rulesConfig } from "../src/helpers/audit"

export default test "Report and Cache Dynamic Formatting", { targets: [ "#standard", "#lint" ] }, [

  test "escapeXml properly escapes &, <, and >", ->
    escaped = escapeXml "a < b && c > d"
    assert.equal escaped, "a &lt; b &amp;&amp; c &gt; d"

  test "formatXml emits structured XML issue nodes", ->
    xml = formatXml
      task: "lint"
      file: "src/sample.coffee"
      line: 42
      column: 5
      code: "single-quotes"
      message: "Single quotes used. Use double quotes exclusively."
      severity: 1
      isError: false
      excerpt: "x = 'single'"

    assert.equal (xml.includes "<issue task=\"lint\" file=\"src/sample.coffee\" line=\"42\" column=\"5\" code=\"single-quotes\" severity=\"warn\">"), true
    assert.equal (xml.includes "<code>x = 'single'</code>"), true
    assert.equal (xml.includes "<message>Single quotes used. Use double quotes exclusively.</message>"), true
    assert.equal (xml.includes "</issue>"), true

  test "formatXml emits error severity when isError or severity is 2", ->
    xml = formatXml
      task: "lint"
      file: "src/sample.coffee"
      line: 10
      message: "Critical error."
      severity: 2
      isError: true

    assert.equal (xml.includes "severity=\"error\""), true

  test "formatPretty formats human-readable glyphs and locations", ->
    pretty = formatPretty
      task: "lint"
      file: "src/sample.coffee"
      line: 15
      column: 3
      code: "forbidden-unless"
      message: "Forbidden keyword 'unless'."
      severity: 1
      isError: false
      excerpt: "unless active"

    assert.equal (pretty.includes "line 15, column 3"), true
    assert.equal (pretty.includes "unless active"), true
    assert.equal (pretty.includes "Forbidden keyword 'unless'."), true

  test "report throws an Error when an issue is missing 'message'", ->
    corruptContext =
      source:
        path: "src/corrupt.coffee"
      issues: [
        line: 5
        code: "invalid"
        # message is missing!
      ]

    threw = false
    try
      report corruptContext
    catch err
      threw = true
      assert.equal (err.message.includes "missing 'message'"), true
      assert.equal (err.message.includes "Run clean task to refresh cache."), true

    assert.equal threw, true

  test "report dynamically emits XML when CI is set or TERM is dumb", ->
    originalCI = process.env.CI
    originalTerm = process.env.TERM
    originalNoColor = process.env.NO_COLOR

    try
      process.env.CI = "true"
      delete process.env.TERM

      logged = []
      originalWarn = console.warn
      console.warn = ( msg ) -> logged.push msg

      context =
        source:
          path: "src/test.coffee"
        issues: [
          task: "lint"
          file: "src/test.coffee"
          line: 1
          column: 1
          code: "single-quotes"
          message: "Single quotes used. Use double quotes exclusively."
          severity: 1
          isError: false
          excerpt: "name = 'test'"
        ]

      report context
      console.warn = originalWarn

      assert.equal logged.length, 1
      assert.equal (logged[ 0 ].startsWith "<issue"), true
      assert.equal (logged[ 0 ].includes "<message>Single quotes used. Use double quotes exclusively.</message>"), true
    finally
      if originalCI? then process.env.CI = originalCI else delete process.env.CI
      if originalTerm? then process.env.TERM = originalTerm else delete process.env.TERM
      if originalNoColor? then process.env.NO_COLOR = originalNoColor else delete process.env.NO_COLOR

  test "report dynamically emits pretty output in interactive console mode", ->
    originalCI = process.env.CI
    originalTerm = process.env.TERM
    originalNoColor = process.env.NO_COLOR

    try
      delete process.env.CI
      delete process.env.NO_COLOR
      process.env.TERM = "xterm-256color"

      logged = []
      originalWarn = console.warn
      console.warn = ( msg ) -> logged.push msg

      context =
        source:
          path: "src/test.coffee"
        issues: [
          task: "lint"
          file: "src/test.coffee"
          line: 12
          column: 4
          code: "line-length"
          message: "Line exceeds 80 characters."
          severity: 1
          isError: false
          excerpt: "x = " + "a".repeat(80)
        ]

      report context
      console.warn = originalWarn

      output = logged.join "\n"
      assert.equal (output.includes "src/test.coffee"), true
      assert.equal (output.includes "line 12, column 4"), true
      assert.equal (output.includes "Line exceeds 80 characters."), true
      assert.equal (output.includes "<issue"), false
    finally
      if originalCI? then process.env.CI = originalCI else delete process.env.CI
      if originalTerm? then process.env.TERM = originalTerm else delete process.env.TERM
      if originalNoColor? then process.env.NO_COLOR = originalNoColor else delete process.env.NO_COLOR

  test "cached task serializes structured issues without pre-rendered text", ->
    tempDir = await fs.mkdtemp path.join os.tmpdir(), "genie-cache-test-"
    relSourcePath = "cache-sample.coffee"
    fullSourcePath = path.join tempDir, relSourcePath
    cacheFilePath = path.join ".genie/coffee/test-cache", "#{ relSourcePath }.json"

    try
      sampleCode = "name = 'test-single'\n"
      await fs.writeFile fullSourcePath, sampleCode, "utf8"

      context =
        root: tempDir
        source:
          path: relSourcePath
        input: sampleCode
        output: "var name;\nname = 'test-single';"

      pipeline = cached "test-cache", [ lint ]
      result = await pipeline context

      assert.equal result.issues.length >= 1, true
      sqIssue = result.issues.find ( i ) -> i.code == "single-quotes"
      assert.equal sqIssue?, true
      assert.equal sqIssue.message, "Single quotes used. Use double quotes exclusively."
      assert.equal (result.issues.every ( i ) -> !i.text?), true

      # Inspect file on disk to confirm 'text' is absent in serialized JSON
      rawCache = await fs.readFile cacheFilePath, "utf8"
      cacheData = JSON.parse rawCache

      assert.equal cacheData.issues.length >= 1, true
      cachedSq = cacheData.issues.find ( i ) -> i.code == "single-quotes"
      assert.equal cachedSq?, true
      assert.equal cachedSq.message, "Single quotes used. Use double quotes exclusively."
      assert.equal (cacheData.issues.every ( i ) -> !i.text?), true

      # Simulate cache hit and verify report formats dynamically
      hitContext =
        root: tempDir
        source:
          path: relSourcePath
      hitResult = await pipeline hitContext
      assert.equal hitResult.issues.length >= 1, true
      assert.equal (hitResult.issues.every ( i ) -> !i.text?), true

    finally
      try
        await fs.unlink cacheFilePath
      catch
        null
      try
        await fs.rm tempDir, recursive: true, force: true
      catch
        null

  test "buildIssuesXml injects matching audit guidelines for unfixable lint codes", ->
    issues = [
      {
        task: "lint"
        line: 10
        code: "postfix-return"
        message: "Postfix conditional with return. Use structural if/else."
      }
      {
        task: "lint"
        line: 25
        code: "c-style-execution"
        message: "C-style function execution."
      }
      {
        task: "lint"
        line: 30
        code: "line-length"
        message: "Line exceeds 80 characters."
      }
      {
        task: "lint"
        line: 40
        code: "multiline-anonymous-combinator"
        message: "Multiline anonymous function passed to combinator."
      }
      {
        task: "lint"
        line: 50
        code: "incidental-comprehension-return"
        message: "Function terminates with a 'for' loop without an explicit 'return'."
      }
      {
        task: "lint"
        line: 60
        code: "max-params"
        message: "Function has too many parameters."
      }
      {
        task: "lint"
        line: 70
        code: "unknown-code"
        message: "Some unknown warning."
      }
    ]

    xml = buildIssuesXml issues, "test.coffee"
    assert ( xml.includes "<guideline>" )
    assert ( xml.includes "Structural Conditionals for Returns" )
    assert ( xml.includes "Function Invocation and Parentheses" )
    assert ( xml.includes "Line Length and Code Layout" )
    assert ( xml.includes "Complex Anonymous Combinator Callbacks" )
    assert ( xml.includes "Interface Contract Return Violations" )
    assert ( xml.includes "Function Length and Single Responsibility" )

    unknownBlock = xml.split( "<issue" ).find ( s ) -> s.includes "unknown-code"
    assert.equal ( unknownBlock.includes "<guideline>" ), false

  test "all audit rules in audit-rules.yaml define id, title, description, stage, and scope", ->
    assert ( rulesConfig.length > 0 )
    for rule in rulesConfig
      assert ( typeof rule.id == "string" ) && ( rule.id.length > 0 )
      assert ( typeof rule.title == "string" ) && ( rule.title.length > 0 )
      assert ( typeof rule.description == "string" ) && ( rule.description.length > 0 )
      assert ( rule.stage in VALID_STAGES )
      assert ( rule.scope in VALID_SCOPES )

  test "validateRuleContract enforces valid stage and scope with defaults", ->
    validRule =
      id: "test-rule"
      title: "Test Title"
      description: "Test Description"
      stage: "contract"
      scope: "project"
    validateRuleContract validRule
    assert.equal validRule.stage, "contract"
    assert.equal validRule.scope, "project"

    ruleWithDefaults =
      id: "test-rule-defaults"
      title: "Test Title"
      description: "Test Description"
    validateRuleContract ruleWithDefaults
    assert.equal ruleWithDefaults.stage, "syntactic"
    assert.equal ruleWithDefaults.scope, "file"

    threwStage = false
    try
      validateRuleContract
        id: "bad-stage"
        title: "Bad"
        description: "Bad"
        stage: "nonexistent"
    catch
      threwStage = true
    assert threwStage

    threwScope = false
    try
      validateRuleContract
        id: "bad-scope"
        title: "Bad"
        description: "Bad"
        scope: "galaxy"
    catch
      threwScope = true
    assert threwScope

  test "groupIssuesByRule groups issues by matching rule type", ->
    sampleIssues = [
      { code: "max-params", line: 10, message: "Too many params" }
      { code: "multiline-anonymous-combinator", line: 20, message: "Multiline combinator" }
      { code: "max-params", line: 30, message: "Another param issue" }
      { code: "custom-unmapped", line: 40, message: "Unmapped issue" }
    ]

    groups = groupIssuesByRule sampleIssues
    assert.equal groups.length, 3

    functionLengthGroup = groups.find ( g ) -> g.ruleKey == "function-length"
    assert functionLengthGroup?
    assert.equal functionLengthGroup.issues.length, 2
    assert.equal functionLengthGroup.rule.title, "Function Length and Single Responsibility"

    combinatorGroup = groups.find ( g ) -> g.ruleKey == "multiline-anonymous-combinator"
    assert combinatorGroup?
    assert.equal combinatorGroup.issues.length, 1

    unmappedGroup = groups.find ( g ) -> g.ruleKey == "custom-unmapped"
    assert unmappedGroup?
    assert.equal unmappedGroup.issues.length, 1

]
