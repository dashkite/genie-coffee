import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"

import { checkCustomRules, checkBlockRules } from "../src/helpers/lint"

export default test "Lint Rules Detection", { targets: [ "#standard", "#lint" ] }, [

  test "single-quotes triggers on single quotes and passes double quotes", ->
    violations = checkCustomRules [ "name = 'dashkite'" ]
    assert.equal violations.filter((v) -> v.code == "single-quotes").length, 1

    clean = checkCustomRules [
      "name = \"dashkite\""
      "quoted = \"don't worry\""
    ]
    assert.equal clean.filter((v) -> v.code == "single-quotes").length, 0

  test "english-operators triggers on English operators and ignores substrings/comments", ->
    violations = checkCustomRules [
      "a and b"
      "a or b"
      "not a"
      "a is b"
      "a isnt b"
    ]
    assert.equal violations.filter((v) -> v.code == "english-operators").length, 5

    clean = checkCustomRules [
      "a && b"
      "a || b"
      "!a"
      "a == b"
      "a != b"
      "island = 'tropical'" # word containing 'is'
      "notification = 1"   # word containing 'not'
      "history = true"      # word containing 'is'
      "text = \"and or not is isnt\"" # inside string
      "# and or not is isnt"        # inside comment
    ]
    assert.equal clean.filter((v) -> v.code == "english-operators").length, 0

  test "postfix-return triggers on postfix conditionals with return", ->
    violations = checkCustomRules [
      "return x if condition"
      "return null unless match?"
    ]
    assert.equal violations.filter((v) -> v.code == "postfix-return").length, 2

    clean = checkCustomRules [
      "if condition"
      "  return x"
    ]
    assert.equal clean.filter((v) -> v.code == "postfix-return").length, 0

  test "c-style-execution triggers on C-style calls and allows implicit/sub-expression calls", ->
    violations = checkCustomRules [
      "fn( arg )"
      "calculate( 1, 2 )"
      "obj.method( x )"
    ]
    assert.equal violations.filter((v) -> v.code == "c-style-execution").length, 3

    clean = checkCustomRules [
      "fn arg"
      "calculate 1, 2"
      "foo ( bar baz ), true"
      "fn()"
      "text = \"fn( arg )\""
      "# fn( arg )"
      "issues.push\n  task: \"audit\""
    ]
    assert.equal clean.filter((v) -> v.code == "c-style-execution").length, 0

  test "line-length triggers only when line exceeds 80 characters", ->
    shortLine = "x = " + "a".repeat(75)
    longLine = "x = " + "a".repeat(80)
    
    assert.equal checkCustomRules([ shortLine ]).filter((v) -> v.code == "line-length").length, 0
    assert.equal checkCustomRules([ longLine ]).filter((v) -> v.code == "line-length").length, 1

  test "forbidden-unless triggers on unless keyword and ignores strings/comments", ->
    violations = checkCustomRules [
      "unless active"
      "value unless present"
    ]
    assert.equal violations.filter((v) -> v.code == "forbidden-unless").length, 2

    clean = checkCustomRules [
      "if !active"
      "value if !present"
      "text = \"do not touch unless in string\""
      "# unless in comment is okay"
    ]
    assert.equal clean.filter((v) -> v.code == "forbidden-unless").length, 0

  test "negation-space triggers on spaces after negation operator", ->
    violations = checkCustomRules [
      "if ! present"
      "value = ! @active"
      "done = ! $ready"
    ]
    assert.equal violations.filter((v) -> v.code == "negation-space").length, 3

    clean = checkCustomRules [
      "if !present"
      "value = !@active"
      "check = !( a && b )"
      "a != b"
    ]
    assert.equal clean.filter((v) -> v.code == "negation-space").length, 0

  test "multiline-anonymous-combinator triggers on multiline callbacks and allows 1-liners", ->
    multiline = [
      "items.map ( item ) ->"
      "  item.id"
      "users.filter ( u ) =>"
      "  u.active"
    ]
    assert.equal checkCustomRules(multiline).filter((v) -> v.code == "multiline-anonymous-combinator").length, 2

    oneLiners = [
      "ids = items.map ( item ) -> item.id"
      "active = users.filter ( u ) => u.active"
      "options.map = ->"
      "map: ->"
    ]
    assert.equal checkCustomRules(oneLiners).filter((v) -> v.code == "multiline-anonymous-combinator").length, 0

  test "redundant-return-await triggers on explicit return await and terminal implicit await", ->
    explicitViolations = checkCustomRules [ "return await api.get \"/data\"" ]
    assert.equal explicitViolations.filter((v) -> v.code == "redundant-return-await").length, 1

    badImplicitAwait = [
      "fetchData = ->"
      "  await api.get \"/data\""
    ]
    assert.equal checkBlockRules(badImplicitAwait).filter((v) -> v.code == "redundant-return-await").length, 1

    goodAwait = [
      "fetchData = ->"
      "  res = await api.get \"/data\""
      "  res.data"
    ]
    assert.equal checkBlockRules(goodAwait).filter((v) -> v.code == "redundant-return-await").length, 0

    conditionalExplicit = [
      "fetchData = ( cond ) ->"
      "  if cond"
      "    return await api.get \"/a\""
    ]
    assert.equal checkBlockRules(conditionalExplicit).filter((v) -> v.code == "redundant-return-await").length, 1

    conditionalImplicit = [
      "fetchData = ( cond ) ->"
      "  if cond"
      "    await api.get \"/a\""
      "  else"
      "    await api.get \"/b\""
    ]
    assert.equal checkBlockRules(conditionalImplicit).filter((v) -> v.code == "redundant-return-await").length, 2

  test "incidental-comprehension-return triggers on trailing for loop missing return", ->
    badLoop = [
      "processItems = ( items ) ->"
      "  for item in items"
      "    process item"
    ]
    assert.equal checkBlockRules(badLoop).filter((v) -> v.code == "incidental-comprehension-return").length, 1

    goodLoop = [
      "processItems = ( items ) ->"
      "  for item in items"
      "    process item"
      "  return"
    ]
    assert.equal checkBlockRules(goodLoop).filter((v) -> v.code == "incidental-comprehension-return").length, 0

  test "avoid-sync-fs triggers on synchronous filesystem calls and allows async/exemptions", ->
    violations = checkCustomRules [
      "data = fs.readFileSync \"foo.txt\""
      "fs.writeFileSync \"bar.txt\", data"
      "if fs.existsSync \"baz.txt\""
      "  content = readFileSync \"test.txt\""
    ]
    assert.equal violations.filter((v) -> v.code == "avoid-sync-fs").length, 4

    clean = checkCustomRules [
      "import fs from \"node:fs/promises\""
      "data = await fs.readFile \"foo.txt\""
      "await fs.writeFile \"bar.txt\", data"
      "await fs.access \"baz.txt\""
      "# fs.readFileSync in comment"
      "text = \"fs.readFileSync inside string\""
    ]
    assert.equal clean.filter((v) -> v.code == "avoid-sync-fs").length, 0

    tasksExempt = checkCustomRules [
      "data = fs.readFileSync \"foo.txt\""
    ], path: "tasks/build.coffee"
    assert.equal tasksExempt.filter((v) -> v.code == "avoid-sync-fs").length, 0

    scriptsExempt = checkCustomRules [
      "data = fs.readFileSync \"foo.txt\""
    ], path: "scripts/test.coffee"
    assert.equal scriptsExempt.filter((v) -> v.code == "avoid-sync-fs").length, 0

]
