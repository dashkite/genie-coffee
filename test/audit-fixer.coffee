import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  AuditFixer
  extractForensicsFromTranscript
} from "../src/helpers/audit-fixer"

export default test "Audit Fixer Agent Invocation & Fallbacks", { targets: [ "#standard" ] }, [

  test "invokes agy audit-fix agent with expected arguments and flags", ->
    called = null
    readCount = 0
    mockExec = ( cmd, args, opts ) ->
      called =
        cmd: cmd
        args: args
        opts: opts
      Promise.resolve stdout: JSON.stringify {
        status: "SUCCESS"
        response: ""
        usage: total_tokens: 150
      }

    mockFs =
      existsSync: -> true
      readFileSync: ->
        readCount++
        if readCount == 1 then "original code" else "refactored code"
      writeFileSync: -> null

    fixer = new AuditFixer {},
      exec: mockExec
      fs: mockFs

    rule = id: "sample-rule", title: "Sample Rule"
    issue = line: 5, message: "Rule violation message"

    await fixer.fix "src/app.coffee", rule, issue

    assert.equal called.cmd, "agy"
    assert.equal ( called.args.includes "--agent" ), true
    assert.equal ( called.args.includes "audit-fix" ), true
    assert.equal ( called.args.includes "--mode" ), true
    assert.equal ( called.args.includes "accept-edits" ), true
    assert.equal ( called.args.includes "--output-format" ), true
    assert.equal ( called.args.includes "json" ), true
    assert.equal ( called.args.includes "--print" ), true
    assert.equal fixer.tokens, 150

  test "applies extracted code fallback when agent produces code in stdout without modifying disk", ->
    written = null
    fileContent = "unfixed = true"
    fixedCode = "fixed = true"

    mockExec = ( cmd, args, opts ) ->
      payload = JSON.stringify {
        status: "SUCCESS"
        response: """
          Here is the fix:
          ```coffeescript
          #{ fixedCode }
          ```
        """
      }
      Promise.resolve stdout: payload

    mockFs =
      existsSync: -> true
      readFileSync: -> fileContent
      writeFileSync: ( f, content ) ->
        written = content

    fixer = new AuditFixer {},
      exec: mockExec
      fs: mockFs

    rule = id: "sample-rule", title: "Sample Rule"
    issue = line: 1, message: "Violation"

    await fixer.fix "src/app.coffee", rule, issue

    assert.equal written, fixedCode

  test "retries when execution encounters transient API errors", ->
    attempts = 0
    mockExec = ( cmd, args, opts ) ->
      attempts++
      if attempts == 1
        Promise.reject new Error "429 ResourceExhausted (rate limit exceeded)"
      else
        payload = JSON.stringify {
          status: "SUCCESS"
          response: "<fixed_code>repaired</fixed_code>"
        }
        Promise.resolve stdout: payload

    mockFs =
      existsSync: -> true
      readFileSync: -> "code"
      writeFileSync: -> null

    fixer = new AuditFixer { retries: 2 },
      exec: mockExec
      fs: mockFs

    rule = id: "sample-rule", title: "Sample Rule"
    issue = line: 1, message: "Violation"

    await fixer.fix "src/app.coffee", rule, issue
    assert.equal attempts, 2

  test "extractForensicsFromTranscript parses denied command cleanly", ->
    sample = """
      {"step_index":1,"status":"ERROR","error":"permission check failed for unsandboxed \\"node -e 'test'\\": user denied permission..."}
    """
    forensics = extractForensicsFromTranscript sample
    assert.equal forensics.deniedCommand, "node -e 'test'"

  test "throws with forensic context when agent attempts a denied command", ->
    mockExec = ->
      Promise.resolve stdout: JSON.stringify {
        conversation_id: "conv-123"
        status: "SUCCESS"
        denied_actions: [ action: "command", display_name: "RunCommand" ]
      }

    transcriptContent = """
      {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT"}
      {"step_index":1,"source":"MODEL","status":"ERROR","error":"permission check failed for unsandboxed \\"python3 -c 'bad()'\\": user denied permission to run command:\\npython3 -c 'bad()'\\nDo not attempt..."}
    """

    mockFs =
      existsSync: -> true
      readFileSync: ( p ) ->
        if p.includes "transcript.jsonl"
          transcriptContent
        else
          "original code"
      writeFileSync: -> null

    fixer = new AuditFixer {},
      exec: mockExec
      fs: mockFs

    rule = id: "sample-rule", title: "Sample Rule"
    issue = line: 10, message: "Too complex"

    errorThrown = null
    try
      await fixer.fix "src/app.coffee", rule, issue
    catch err
      errorThrown = err

    assert errorThrown?
    assert ( errorThrown.message.includes "Fixer attempted denied command" )
    assert ( errorThrown.message.includes "python3 -c 'bad()'" )

  test "throws with explanation when agent produces no changes and leaves explanation", ->
    mockExec = ->
      Promise.resolve stdout: JSON.stringify {
        conversation_id: "conv-456"
        status: "SUCCESS"
        response: "The line cannot be shortened without breaking public API."
      }

    mockFs =
      existsSync: -> true
      readFileSync: -> "original code"
      writeFileSync: -> null

    fixer = new AuditFixer {},
      exec: mockExec
      fs: mockFs

    rule = id: "sample-rule", title: "Sample Rule"
    issue = line: 1, message: "Line too long"

    errorThrown = null
    try
      await fixer.fix "src/app.coffee", rule, issue
    catch err
      errorThrown = err

    assert errorThrown?
    assert ( errorThrown.message.includes "Fixer produced no changes" )
    assert ( errorThrown.message.includes "without breaking public API" )

  test "batches multiple issues into prompt xml", ->
    capturedPrompt = null
    readCount = 0
    mockExec = ( cmd, args, opts ) ->
      printIdx = args.indexOf "--print"
      capturedPrompt = args[ printIdx + 1 ]
      Promise.resolve stdout: JSON.stringify {
        status: "SUCCESS"
        response: "<fixed_code>repaired</fixed_code>"
      }

    mockFs =
      existsSync: -> true
      readFileSync: ->
        readCount++
        if readCount == 1 then "original" else "repaired"
      writeFileSync: -> null

    fixer = new AuditFixer {},
      exec: mockExec
      fs: mockFs

    rule = id: "function-length", title: "Function Length"
    issues = [
      { line: 10, message: "Func A too long" }
      { line: 25, message: "Func B too long" }
    ]

    await fixer.fix "src/app.coffee", rule, issues
    assert ( capturedPrompt.includes "line=\"10\"" )
    assert ( capturedPrompt.includes "line=\"25\"" )
    assert ( capturedPrompt.includes "Func A too long" )
    assert ( capturedPrompt.includes "Func B too long" )

]
