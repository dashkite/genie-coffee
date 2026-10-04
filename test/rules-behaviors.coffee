import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"

import Conditions from "../src/helpers/rules/conditions"
import Actions from "../src/helpers/rules/actions"
import { fix, resolveAndApplyEdits } from "../src/helpers/rules/runner"

export default test "Rule Safe Splicer & Edit Resolution", { targets: [ "#standard", "#lint" ] }, [

  test "actions & fix: applies declarative splices and compound fixes cleanly", ->
    rules = [
      {
        id: "english-operators"
        condition:
          "english-operators": true
        action:
          splice:
            and: "&&"
            or: "||"
            not: "!"
            is: "=="
            isnt: "!="
      }
      {
        id: "forbidden-unless"
        condition:
          "forbidden-unless": true
        action:
          splice: "if !"
      }
      {
        id: "negation-space"
        condition:
          "negation-space": true
        action:
          splice: ""
      }
    ]

    r1 = fix { input: "a and b" }, rules
    assert.equal r1.output, "a && b"

    r2 = fix { input: "value unless present" }, rules
    assert.equal r2.output, "value if !present"

    r3 = fix { input: "run() if ! ready" }, rules
    assert.equal r3.output, "run() if !ready"

    # Compound fixes on single line
    r4 = fix { input: "value unless active and ready" }, rules
    assert.equal r4.output, "value if !active && ready"

    r5 = fix { input: "unless a is b\n  return false" }, rules
    assert.equal r5.output, "if !a == b\n  return false"

    # Preserves strings containing interpolations and operators
    snippet = "throw new Error \"Source URL not found in graph sources: \#{sourceUrl}\""
    r6 = fix { input: snippet }, rules
    assert.equal r6.output, snippet

  test "resolveAndApplyEdits: safely drops overlapping edits and logs warning", ->
    capturedWarnings = []
    originalWarn = console.warn
    console.warn = ( args... ) -> capturedWarnings.push args.join " "

    try
      # Edit 1: [ 0, 10 ) -> "hello"
      # Edit 2: [ 5, 15 ) -> "world" (conflicts with Edit 1)
      # Edit 3: [ 20, 25 ) -> "there" (disjoint)
      input = "012345678901234567890123456789"
      edits = [
        { ruleId: "rule-1", range: [ 0, 10 ], text: "HELLO" }
        { ruleId: "rule-2", range: [ 5, 15 ], text: "WORLD" }
        { ruleId: "rule-3", range: [ 20, 25 ], text: "THERE" }
      ]

      result = resolveAndApplyEdits input, edits, "test-file.coffee"
      assert.equal result.conflicts.length, 1
      assert.equal result.conflicts[ 0 ].ruleId, "rule-2"
      assert.equal result.appliedEdits.length, 2
      # Result should have HELLO at 0..10 and THERE at 20..25, with 10..20 unchanged
      assert.equal result.output, "HELLO0123456789THERE56789"
      assert ( capturedWarnings.some ( msg ) -> msg.includes "overlaps with previous edit" )
    finally
      console.warn = originalWarn

  test "fix: multi-pass convergence iteratively applies subsequent edits and refreshes issue coordinates", ->
    rules = [
      {
        id: "english-operators"
        condition:
          "english-operators": true
        action:
          splice:
            and: "&&"
            or: "||"
            not: "!"
      }
      {
        id: "forbidden-unless"
        condition:
          "forbidden-unless": true
        action:
          splice: "if !"
      }
      {
        id: "line-length"
        condition:
          "line-length":
            "max-length": 40
      }
    ]

    # Input has:
    # Line 1: 'value unless not active'
    # Line 2: A long line that exceeds 40 characters
    longLine = "x = " + "a".repeat( 45 )
    input = "value unless not active\n#{ longLine }"

    res = fix { input }, rules
    # In pass 1: 'unless ' -> 'if !'
    # In pass 2: 'not ' -> '!'
    # Resulting line 1: 'value if !!active'
    assert res.changed
    assert res.output.includes "value if !!active"
    assert ( res.passes >= 2 )

    # Verify re-evaluated issues on final text:
    # The fixable issues on line 1 are completely gone, and the unfixable line-length issue on line 2 remains
    assert.equal res.issues.length, 1
    assert.equal res.issues[ 0 ].code, "line-length"
    assert.equal res.issues[ 0 ].line, 2

]

