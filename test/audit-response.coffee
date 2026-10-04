import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  parseAgentResponse
  parseEscalation
  parseFixedCode
  isPlaceholderText
  validateLineCoordinate
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
} from "../src/helpers/audit-response"

export default test "Audit Response Boundary Validation", { targets: [ "#standard" ] }, [

  test "parseFixedCode extracts code cleanly from fixed_code tag", ->
    raw = """
      Here is the updated code:
      <fixed_code>
      processItem = ( item ) ->
        item.value * 2
      </fixed_code>
    """
    result = parseFixedCode raw
    assert result?
    assert.equal result.type, "fixed_code"
    assert.equal result.code, "processItem = ( item ) ->\n  item.value * 2"

  test "parseFixedCode falls back to markdown code fence", ->
    raw = """
      ```coffeescript
      x = 10
      ```
    """
    result = parseFixedCode raw
    assert result?
    assert.equal result.type, "fixed_code"
    assert.equal result.code, "x = 10"

  test "parseEscalation extracts line and message from escalation tag", ->
    raw = """
      <escalation line="42">
        <message>The contract for session lifecycle is ambiguous during recycle.</message>
      </escalation>
    """
    result = parseEscalation raw, lineCount: 100
    assert result?
    assert.equal result.type, "escalation"
    assert.equal result.line, 42
    assert.equal result.message, "The contract for session lifecycle is ambiguous during recycle."

  test "parseEscalation supports module-level escalation without line", ->
    raw = """
      <escalation>
        <message>The architectural division between checker and fixer needs redesign.</message>
      </escalation>
    """
    result = parseEscalation raw
    assert result?
    assert.equal result.type, "escalation"
    assert.equal result.line, undefined
    assert ( result.message.includes "architectural division" )

  test "parseEscalation parses legacy issue tag with needs-review", ->
    raw = """
      <issue line="15" severity="needs-review">
        <message>State machine cycle detected between rules.</message>
      </issue>
    """
    result = parseEscalation raw, lineCount: 50
    assert result?
    assert.equal result.type, "escalation"
    assert.equal result.line, 15
    assert.equal result.message, "State machine cycle detected between rules."

  test "isPlaceholderText detects prompt template placeholder echoes", ->
    assert ( isPlaceholderText "Explanation of the architectural question for developer review" )
    assert ( isPlaceholderText "Explanation of architectural question for developer review" )
    assert ( isPlaceholderText "Why developer intervention is required" )
    assert ( isPlaceholderText "<YOUR_EXPLANATION HERE>" )
    assert ( isPlaceholderText "" )
    assert !( isPlaceholderText "Recycling the agent session causes a memory leak because process handles remain open." )

  test "parseEscalation rejects placeholder text with PlaceholderEchoError", ->
    raw = """
      <escalation line="10">
        <message>Explanation of the architectural question for developer review</message>
      </escalation>
    """
    threw = false
    try
      parseEscalation raw, lineCount: 50
    catch error
      threw = true
      assert ( error instanceof PlaceholderEchoError )
      assert ( error instanceof ProtocolViolationError )
    assert threw

  test "parseEscalation rejects invalid line coordinates with InvalidCoordinateError", ->
    outOfBounds = """
      <escalation line="999">
        <message>Real architectural question</message>
      </escalation>
    """
    threw = false
    try
      parseEscalation outOfBounds, lineCount: 50
    catch error
      threw = true
      assert ( error instanceof InvalidCoordinateError )
    assert threw

  test "parseAgentResponse parses fixed code when present", ->
    raw = "<fixed_code>\nx = 1\n</fixed_code>"
    result = parseAgentResponse raw
    assert.equal result.type, "fixed_code"
    assert.equal result.code, "x = 1"

  test "parseAgentResponse parses escalation when present", ->
    raw = """
      <escalation line="5">
        <message>The method signature must change to return a Promise.</message>
      </escalation>
    """
    result = parseAgentResponse raw, lineCount: 20
    assert.equal result.type, "escalation"
    assert.equal result.line, 5

  test "parseAgentResponse throws ProtocolViolationError on conversational rambling without tags", ->
    raw = "I reviewed the code and I think we should refactor it later, but I made no changes."
    threw = false
    try
      parseAgentResponse raw
    catch error
      threw = true
      assert ( error instanceof ProtocolViolationError )
    assert threw

  test "parseAgentResponse returns empty for blank response", ->
    assert.equal ( parseAgentResponse "" ).type, "empty"
    assert.equal ( parseAgentResponse "   " ).type, "empty"

  test "parseAgentResponse parses structured JSON fixed with code", ->
    raw = JSON.stringify
      status: "fixed"
      code: "a = 1\nb = 2"
    result = parseAgentResponse raw
    assert.equal result.type, "fixed_code"
    assert.equal result.status, "fixed"
    assert.equal result.code, "a = 1\nb = 2"

  test "parseAgentResponse parses structured JSON fixed without code", ->
    raw = JSON.stringify
      status: "fixed"
    result = parseAgentResponse raw
    assert.equal result.type, "fixed"
    assert.equal result.status, "fixed"

  test "parseAgentResponse parses structured JSON escalation", ->
    raw = JSON.stringify
      status: "escalation"
      line: 12
      message: "Refactoring requires breaking changes to external callers."
    result = parseAgentResponse raw, lineCount: 50
    assert.equal result.type, "escalation"
    assert.equal result.status, "escalation"
    assert.equal result.line, 12
    assert.equal result.message, "Refactoring requires breaking changes to external callers."

  test "parseAgentResponse parses structured JSON false-positive", ->
    raw = JSON.stringify
      status: "false-positive"
      line: 30
      message: "Synchronous file check is part of build orchestration script."
    result = parseAgentResponse raw, lineCount: 50
    assert.equal result.type, "false-positive"
    assert.equal result.status, "false-positive"
    assert.equal result.line, 30
    assert.equal result.message, "Synchronous file check is part of build orchestration script."

  test "parseAgentResponse parses markdown fenced JSON", ->
    raw = """
      ```json
      {
        "status": "false-positive",
        "line": 5,
        "message": "Valid CLI invocation."
      }
      ```
    """
    result = parseAgentResponse raw, lineCount: 20
    assert.equal result.type, "false-positive"
    assert.equal result.status, "false-positive"
    assert.equal result.line, 5
    assert.equal result.message, "Valid CLI invocation."

  test "parseEscalation preserves nested XML tags without degrading to [object Object]", ->
    raw = """
      <escalation line="10">
        <message>Changing method to return Promise<Array> breaks synchronous caller.</message>
      </escalation>
    """
    result = parseEscalation raw, lineCount: 50
    assert.equal result.type, "escalation"
    assert.equal result.line, 10
    assert ( result.message.includes "Promise" )
    assert !( result.message.includes "[object Object]" )

  test "parseAgentResponse rejects placeholder text in structured JSON escalation", ->
    raw = JSON.stringify
      status: "escalation"
      line: 10
      message: "Explanation of the architectural question for developer review"
    threw = false
    try
      parseAgentResponse raw, lineCount: 50
    catch error
      threw = true
      assert ( error instanceof PlaceholderEchoError )
    assert threw

]
