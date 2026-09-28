import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import CoffeeScript from "coffeescript"

import Conditions from "../src/helpers/rules/conditions"
import Actions from "../src/helpers/rules/actions"
import { evaluate, fix, resolveAndApplyEdits, prepareContext } from "../src/helpers/rules/runner"

export default test "Rule Behaviors & Safe Splicer", { targets: [ "standard", "lint" ] }, [

  test "match-tokens: english-operators matches operators and ignores strings/interpolations/comments", ->
    rule =
      id: "english-operators"
      severity: 2
      message: "Forbidden English operator."
      condition:
        "match-tokens":
          types: [ "LOGIC", "COMPARE", "UNARY", "UNARY_MATH", "&&", "||" ]
          values: [ "and", "or", "not", "is", "isnt" ]

    violations = evaluate { input: "a and b\na or b\nnot a\na is b\na isnt b" }, [ rule ]
    assert.equal violations.length, 5

    clean = evaluate {
      input: """
        a && b
        a || b
        !a
        a == b
        a != b
        text = "and or not is isnt in string"
        interpolated = "Source URL not found in graph: \#{sourceUrl}"
        # and or not is isnt in comment
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-tokens: forbidden-unless matches unless and ignores strings/comments", ->
    rule =
      id: "forbidden-unless"
      severity: 2
      message: "Forbidden English keyword 'unless'."
      condition:
        "match-tokens":
          types: [ "IF", "POST_IF" ]
          values: [ "unless" ]

    violations = evaluate { input: "unless active\n  run()\nvalue unless ready" }, [ rule ]
    assert.equal violations.length, 2

    clean = evaluate {
      input: """
        if !active
          run()
        value if !ready
        text = "unless in string literal"
        # unless in comment
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-tokens: negation-space matches spaces after ! and ignores !( ... ) and !=", ->
    rule =
      id: "negation-space"
      severity: 2
      message: "Space after negation operator."
      condition:
        "match-tokens":
          types: [ "UNARY", "UNARY_MATH" ]
          value: "!"
          spaced: true

    violations = evaluate { input: "run() if ! ready\nvalue = ! @active\ndone = ! $ready" }, [ rule ]
    assert.equal violations.length, 3

    clean = evaluate {
      input: """
        run() if !ready
        value = !@active
        done = !$ready
        check = !( a && b )
        a != b
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-tokens: single-quotes matches single quotes and ignores double quotes with apostrophes", ->
    rule =
      id: "single-quotes"
      severity: 2
      message: "Single quotes used."
      condition:
        "match-tokens":
          quote: "'"

    violations = evaluate { input: "name = 'dashkite'" }, [ rule ]
    assert.equal violations.length, 1

    clean = evaluate {
      input: """
        name = "dashkite"
        quoted = "don't worry"
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-tokens: c-style-execution matches parenthesized calls with arguments", ->
    rule =
      id: "c-style-execution"
      severity: 2
      message: "C-style function execution."
      condition:
        "match-tokens":
          "c-style": true

    violations = evaluate { input: "fn( arg )\ncalculate( 1, 2 )\nobj.method( x )" }, [ rule ]
    assert.equal violations.length, 3

    clean = evaluate {
      input: """
        fn arg
        calculate 1, 2
        foo ( bar baz ), true
        fn()
        text = "fn( arg )"
        # fn( arg )
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-tokens: postfix-return matches postfix return statements", ->
    rule =
      id: "postfix-return"
      severity: 2
      message: "Postfix conditional with return."
      condition:
        "match-tokens":
          sequence: [ "RETURN", "POST_IF" ]

    violations = evaluate { input: "return x if condition\nreturn null unless match?" }, [ rule ]
    assert.equal violations.length, 2

    clean = evaluate {
      input: """
        if condition
          return x
        if match?
          return null
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-ast: multiline-anonymous-combinator flags multiline callbacks and allows 1-liners", ->
    rule =
      id: "multiline-anonymous-combinator"
      severity: 2
      message: "Multiline anonymous function passed to combinator."
      condition:
        "match-ast":
          "multiline-combinator": true

    violations = evaluate {
      input: """
        items.map ( item ) ->
          item.id
        users.filter ( u ) =>
          u.active
      """
    }, [ rule ]
    assert.equal violations.length, 2

    clean = evaluate {
      input: """
        ids = items.map ( item ) -> item.id
        active = users.filter ( u ) => u.active
        options.map = ->
        map: ->
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-ast: redundant-return-await flags explicit and implicit terminal await", ->
    rule =
      id: "redundant-return-await"
      severity: 1
      message: "Redundant await on return."
      condition:
        "match-ast":
          "redundant-return-await": true

    violations = evaluate {
      input: """
        fn1 = ->
          return await api.get "/data"
        fn2 = ->
          await api.get "/data"
      """
    }, [ rule ]
    assert.equal violations.length, 2

    clean = evaluate {
      input: """
        fn = ->
          res = await api.get "/data"
          res.data
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-ast: incidental-comprehension-return flags trailing loop missing return", ->
    rule =
      id: "incidental-comprehension-return"
      severity: 2
      message: "Trailing for loop missing return."
      condition:
        "match-ast":
          "terminal-comprehension-missing-return": true

    violations = evaluate {
      input: """
        processItems = ( items ) ->
          for item in items
            process item
      """
    }, [ rule ]
    assert.equal violations.length, 1

    clean = evaluate {
      input: """
        processItems = ( items ) ->
          for item in items
            process item
          return
      """
    }, [ rule ]
    assert.equal clean.length, 0

  test "match-lines: line-length flags lines exceeding limit", ->
    rule =
      id: "line-length"
      severity: 1
      message: "Line exceeds 100 characters."
      condition:
        "match-lines":
          "max-length": 100

    violations = evaluate { input: "x = " + "a".repeat( 100 ) }, [ rule ]
    assert.equal violations.length, 1

    clean = evaluate { input: "x = " + "a".repeat( 95 ) }, [ rule ]
    assert.equal clean.length, 0

  test "actions & fix: applies declarative splices and compound fixes cleanly", ->
    rules = [
      {
        id: "english-operators"
        condition:
          "match-tokens":
            types: [ "LOGIC", "COMPARE", "UNARY", "UNARY_MATH", "&&", "||" ]
            values: [ "and", "or", "not", "is", "isnt" ]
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
          "match-tokens":
            types: [ "IF", "POST_IF" ]
            values: [ "unless" ]
            "consume-trailing-whitespace": true
        action:
          splice: "if !"
      }
      {
        id: "negation-space"
        condition:
          "match-tokens":
            types: [ "UNARY", "UNARY_MATH" ]
            value: "!"
            spaced: true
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
    snippet = 'throw new Error "Source URL not found in graph sources: #{sourceUrl}"'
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

]
