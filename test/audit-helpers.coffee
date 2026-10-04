import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  isTransientError
  extractForensicsFromTranscript
  assertNoDeniedActions
  parseFixResult
} from "../src/helpers/audit-fixer"
import {
  buildIssuesXml
  buildAuditFixPrompt
  extractFixedCode
  extractEscalation
} from "../src/helpers/audit-fix"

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

  test "extractFixedCode extracts code from fixed_code tags and fences", ->
    tagged = "<fixed_code>\nx = 1\n</fixed_code>"
    assert.equal ( extractFixedCode tagged, "original" ), "x = 1"

    fenced = "```coffeescript\ny = 2\n```"
    assert.equal ( extractFixedCode fenced, "original" ), "y = 2"

    fallback = "No code provided"
    assert.equal ( extractFixedCode fallback, "original" ), "original"

  test "extractEscalation parses needs-review message and returns null otherwise", ->
    escalationOutput = """
      <issue severity="needs-review">
        <message>Requires redesigning interface contract for cache teardown.</message>
      </issue>
    """
    result = extractEscalation escalationOutput
    assert.equal result, "Requires redesigning interface contract for cache teardown."

    cleanCode = "<fixed_code>\nx = 1\n</fixed_code>"
    assert.equal ( extractEscalation cleanCode ), null

  test "extractEscalation parses new escalation tag with line attribute", ->
    escalationOutput = """
      <escalation line="15">
        <message>Ambiguous lifecycle hook contract requires developer decision.</message>
      </escalation>
    """
    result = extractEscalation escalationOutput
    assert.equal result, "Ambiguous lifecycle hook contract requires developer decision."

]
