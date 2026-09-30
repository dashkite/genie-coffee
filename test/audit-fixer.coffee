import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditFixer } from "../src/helpers/audit-fixer"

export default test "Audit Fixer Agent Invocation & Fallbacks", { targets: [ "#standard" ] }, [

  test "invokes agy audit-fix agent with expected arguments and flags", ->
    called = null
    mockExec = ( cmd, args, opts ) ->
      called =
        cmd: cmd
        args: args
        opts: opts
      Promise.resolve stdout: "Refactored cleanly"

    mockFs =
      existsSync: -> true
      readFileSync: -> "original code"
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
    assert.equal ( called.args.includes "--print" ), true

  test "applies extracted code fallback when agent produces code in stdout without modifying disk", ->
    written = null
    fileContent = "unfixed = true"
    fixedCode = "fixed = true"

    mockExec = ( cmd, args, opts ) ->
      Promise.resolve stdout: """
        Here is the fix:
        ```coffeescript
        #{ fixedCode }
        ```
      """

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
        Promise.resolve stdout: "Success after retry"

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

]
