import fs from "node:fs"
import os from "node:os"
import path from "node:path"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  isTransientError
  extractForensicsFromTranscript
  assertNoDeniedActions
  parseFixResult
  resolveFixerSchemaPath
  formatAgentArguments
  checkDiskChanges
  checkRepoStateChanged
  cleanMcpToolName
  handleFixRetry
} from "../src/helpers/audit-fixer"
import { getRepoStateHash } from "../src/helpers/repo-state"
import {
  buildIssuesXml
  buildAuditFixPrompt
  formatScopePolicy
  formatMandatoryInstructions
} from "../src/helpers/audit-fix"
import { parseAuditOutput } from "../src/helpers/audit"

export default test "Audit Forensics & Fix Helpers", { targets: [ "#standard" ] }, [

  test "extractForensicsFromTranscript parses denied command cleanly", ->
    sample = """
      {"step_index":1,"status":"ERROR","error":"permission check failed for unsandboxed \\"node -e 'test'\\": user denied permission..."}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.deniedCommand, "node -e 'test'"

  test "extractForensicsFromTranscript captures lastAttemptedCommand from tool_calls when step.error is absent", ->
    sample = """
      {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"run_command","args":{"CommandLine":"\\"pnpm run test:audit\\""}}]}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.lastAttemptedCommand, "pnpm run test:audit"

  test "extractForensicsFromTranscript parses denied MCP tool cleanly", ->
    sample = """
      {"step_index":1,"status":"ERROR","error":"permission check failed for mcp \\"safe_find/safe_find\\": user denied permission for mcp(safe_find/safe_find)"}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.deniedMcpTool, "safe_find/safe_find"

  test "extractForensicsFromTranscript captures lastAttemptedMcpTool from tool_calls", ->
    sample = """
      {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"safe_find","ToolName":"safe_find"}}]}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.lastAttemptedMcpTool, "safe_find/safe_find"

  test "extractForensicsFromTranscript sanitizes escaped quotes in MCP tool calls", ->
    sample = """
      {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","tool_calls":[{"name":"call_mcp_tool","args":{"ServerName":"\\"safe_fs\\"","ToolName":"\\"safe_find\\""}}]}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.lastAttemptedMcpTool, "safe_fs/safe_find"

  test "handleFixRetry throws immediately for developer escalation errors", ->
    escalationError = new Error "Needs developer intervention"
    escalationError.isNeedsReview = true
    threw = false
    try
      await handleFixRetry 1, 3, escalationError
    catch err
      threw = true
      assert.equal err.isNeedsReview, true
    assert threw

  test "handleFixRetry throws when max retries are exceeded", ->
    error = new Error "Persistent tool denial"
    threw = false
    try
      await handleFixRetry 3, 3, error
    catch err
      threw = true
      assert.equal err.message, "Persistent tool denial"
    assert threw

  test "assertNoDeniedActions surfaces exact MCP tool from forensics", ->
    deniedActions = [ { action: "call_mcp_tool", display_name: "CallMcpTool" } ]
    forensics = lastAttemptedMcpTool: "safe_find/safe_find"
    error = null
    try
      assertNoDeniedActions deniedActions, forensics
    catch err
      error = err
    assert error?
    assert ( error.message.includes "Fixer attempted denied MCP tool: `safe_find/safe_find`" )

  test "assertNoDeniedActions surfaces exact command from forensics when action name is generic", ->
    deniedActions = [ { action: "command", display_name: "RunCommand" } ]
    forensics = lastAttemptedCommand: "pnpm run test:audit"
    error = null
    try
      assertNoDeniedActions deniedActions, forensics
    catch err
      error = err
    assert error?
    assert ( error.message.includes "Fixer attempted denied command: `pnpm run test:audit`" )

  test "extractForensicsFromTranscript parses command failure cleanly", ->
    sample = """
      {"step_index":1,"status":"DONE","content":"The command exited with code 1.\\nAssertion failed"}
    """
    forensics = extractForensicsFromTranscript sample
    assert ( forensics?.testFailure?.includes "The command exited with code 1" )

  test "isTransientError classifies HTTP 429 and 5xx as transient", ->
    assert.equal ( isTransientError { type: "http", code: 429 } ), true
    assert.equal ( isTransientError { type: "http", code: 500 } ), true
    assert.equal ( isTransientError { type: "http", code: 503 } ), true
    assert.equal ( isTransientError { type: "http", code: 404 } ), false
    assert.equal ( isTransientError { type: "http", code: 400 } ), false

  test "isTransientError classifies network error codes as transient", ->
    assert.equal ( isTransientError { code: "ETIMEDOUT" } ), true
    assert.equal ( isTransientError { code: "ECONNRESET" } ), true
    assert.equal ( isTransientError { code: "ENOENT" } ), false
    assert.equal ( isTransientError new Error "Generic error" ), false

  test "isTransientError classifies structured stream interruption as transient", ->
    streamError = new Error "Subprocess stream was interrupted"
    streamError.code = "ERR_STREAM_INTERRUPTED"
    assert.equal ( isTransientError streamError ), true
    assert.equal ( isTransientError { code: "ERR_STREAM_INTERRUPTED" } ), true
    assert.equal ( isTransientError new Error "The stream was interrupted" ), false
    assert.equal ( isTransientError "stream was interrupted" ), false

  test "parseFixResult normalizes stream interruption into ERR_STREAM_INTERRUPTED", ->
    threw = false
    try
      parseFixResult "The stream was interrupted. Please continue the task you were working on."
    catch err
      threw = true
      assert.equal err.code, "ERR_STREAM_INTERRUPTED"
    assert threw

  test "buildIssuesXml formats issue nodes with line, task, and code", ->
    issues = [
      { line: 12, code: "line-length", message: "Line exceeds 80 chars" }
      { line: 25, code: "single-quotes", message: "Use double quotes" }
    ]
    xml = buildIssuesXml issues, "src/example.coffee"
    assert ( xml.includes "line=\"12\"" )
    assert ( xml.includes "code=\"line-length\"" )
    assert ( xml.includes "Line exceeds 80 chars" )
    assert ( xml.includes "line=\"25\"" )
    assert ( xml.includes "code=\"single-quotes\"" )

  test "buildAuditFixPrompt includes rule description and remediation guidance", ->
    rule =
      title: "Line Length"
      description: "Keep lines within 80 chars."
      fix:
        prompt: "Use natural string wrapping across multiple lines."
    prompt = buildAuditFixPrompt "src/foo.coffee", "code = 1", rule, "<issue/>"
    assert ( prompt.includes "Line Length" )
    assert ( prompt.includes "Keep lines within 80 chars." )
    assert ( prompt.includes "Remediation Guidance:" )
    assert ( prompt.includes "Use natural string wrapping across multiple lines." )
    assert ( prompt.includes "<issue/>" )
    assert ( prompt.includes "scope=\"file\"" )
    assert ( prompt.includes "stage=\"syntactic\"" )
    assert ( prompt.includes "Surgical Single-File Scope" )

  test "buildAuditFixPrompt generates project-scoped prompt for multi-file rules", ->
    rule =
      id: "contract-boundary-enforcement"
      stage: "contract"
      scope: "project"
      title: "Contract-Based Boundary Enforcement"
      description: "Ensure preconditions are strictly enforced."
      fix:
        prompt: "Validate preconditions strictly at public entry points."
    prompt = buildAuditFixPrompt "src/boundary.coffee", "check = ->", rule, "<issue/>"
    assert ( prompt.includes "scope=\"project\"" )
    assert ( prompt.includes "stage=\"contract\"" )
    assert ( prompt.includes "<scope_policy type=\"project\">" )
    assert ( prompt.includes "Multi-File Refactoring Scope" )
    assert ( prompt.includes "Project Refactoring Scope:" )
    assert ( prompt.includes "git grep" )
    assert ( prompt.includes "safe_fs/*" )

  test "formatMandatoryInstructions adapts based on scope parameter", ->
    fileInstructions = formatMandatoryInstructions "src/target.coffee", "file"
    assert ( fileInstructions.includes "Surgical Scope:" )
    assert ( fileInstructions.includes "Do NOT modify other files" )
    assert !( fileInstructions.includes "Project Refactoring Scope:" )

    projectInstructions = formatMandatoryInstructions "src/target.coffee", "project"
    assert ( projectInstructions.includes "Project Refactoring Scope:" )
    assert ( projectInstructions.includes "Multi-file inspection" )
    assert !( projectInstructions.includes "Do NOT modify other files" )

  test "resolveFixerSchemaPath locates canonical audit-fix-response.json schema", ->
    schemaPath = resolveFixerSchemaPath()
    assert fs.existsSync schemaPath
    content = fs.readFileSync schemaPath, "utf8"
    schema = JSON.parse content
    assert.equal schema.type, "object"
    assert ( "false-positive" in schema.properties.status.enum )

  test "formatAgentArguments includes --json-schema argument pointing to valid schema", ->
    args = formatAgentArguments "audit-fix", "prompt text"
    assert ( "--json-schema" in args )
    index = args.indexOf "--json-schema"
    assert fs.existsSync args[ index + 1 ]

  test "parseAuditOutput parses structured JSON object with issues array", ->
    raw = JSON.stringify
      issues: [
        { line: 42, message: "Violation of contract", severity: "warn" }
        { line: 55, message: "Ambiguity", severity: "needs-review" }
      ]
    issues = parseAuditOutput raw, "test-rule"
    assert.equal issues.length, 2
    assert.equal issues[ 0 ].line, 42
    assert.equal issues[ 0 ].code, "test-rule"
    assert.equal issues[ 0 ].message, "Violation of contract"
    assert.equal issues[ 0 ].severity, "warn"
    assert.equal issues[ 1 ].line, 55
    assert.equal issues[ 1 ].severity, "needs-review"

  test "parseAuditOutput parses markdown fenced JSON object", ->
    raw = """
      ```json
      {
        "issues": [
          { "line": 10, "message": "Fenced issue", "severity": "warn" }
        ]
      }
      ```
    """
    issues = parseAuditOutput raw, "test-rule"
    assert.equal issues.length, 1
    assert.equal issues[ 0 ].line, 10
    assert.equal issues[ 0 ].message, "Fenced issue"

  test "parseAuditOutput returns empty array for empty issues object or empty array", ->
    assert.equal ( parseAuditOutput "{\"issues\":[]}", "test-rule" ).length, 0
    assert.equal ( parseAuditOutput "[]", "test-rule" ).length, 0
    assert.equal ( parseAuditOutput "", "test-rule" ).length, 0

  test "checkDiskChanges detects file modifications cleanly", ->
    tempFile = path.join os.tmpdir(), "genie-disk-change-#{ Date.now() }.coffee"
    try
      fs.writeFileSync tempFile, "initial = 1\n", "utf8"
      unchanged = await checkDiskChanges tempFile, "initial = 1\n"
      assert.equal unchanged, null

      fs.writeFileSync tempFile, "modified = 2\n", "utf8"
      changed = await checkDiskChanges tempFile, "initial = 1\n"
      assert.equal changed, "modified = 2\n"
    finally
      try fs.unlinkSync tempFile catch

  test "checkRepoStateChanged detects repository working tree divergence", ->
    assert.equal ( checkRepoStateChanged null ), false
    currentHash = getRepoStateHash()
    assert.equal ( checkRepoStateChanged currentHash ), false
    assert.equal ( checkRepoStateChanged "0000000000000000000000000000000000000000" ), true

]
