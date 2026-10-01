import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditChecker } from "../src/helpers/audit-checker"

export default test "Audit Checker Traversal & Violation Search", { targets: [ "#standard" ] }, [

  test "findViolation short-circuits on the first detected violation", ->
    mockFs =
      existsSync: ( f ) -> true
      readFileSync: ( f ) -> "content of #{ f }"

    mockClient =
      checkRule: ( content, file, rule ) ->
        if file == "b.coffee" && rule.id == "rule-2"
          Promise.resolve issues: [ { line: 10, message: "Violation in B" } ]
        else
          Promise.resolve issues: []

    rules = [
      { id: "rule-1", title: "Rule 1" }
      { id: "rule-2", title: "Rule 2" }
    ]

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: rules

    violation = await checker.findViolation [ "a.coffee", "b.coffee", "c.coffee" ]
    assert violation?
    assert.equal violation.file, "b.coffee"
    assert.equal violation.rule.id, "rule-2"
    assert.equal violation.issue.line, 10
    assert.equal violation.issue.message, "Violation in B"
    assert.equal violation.issues.length, 1

  test "findViolation returns all issues for the flagged rule in the file", ->
    mockFs =
      existsSync: -> true
      readFileSync: -> "multiple issues content"

    mockClient =
      checkRule: ( content, file, rule ) ->
        Promise.resolve issues: [
          { line: 10, message: "Issue 1" }
          { line: 20, message: "Issue 2" }
          { line: 30, message: "Issue 3" }
        ]

    rules = [ { id: "rule-1", title: "Rule 1" } ]

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: rules

    violation = await checker.findViolation [ "multi.coffee" ]
    assert.equal violation.issues.length, 3
    assert.equal violation.issues[ 0 ].line, 10
    assert.equal violation.issues[ 1 ].line, 20
    assert.equal violation.issues[ 2 ].line, 30

  test "caches audit results by content hash and rule id", ->
    evalCount = 0
    mockFs =
      existsSync: -> true
      readFileSync: -> "cached content"

    mockClient =
      checkRule: ( content, file, rule ) ->
        evalCount++
        Promise.resolve issues: []

    rules = [ { id: "rule-1", title: "Rule 1" } ]

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: rules

    # First check: evaluates via client
    await checker.findViolation [ "same.coffee" ]
    assert.equal evalCount, 1

    # Second check with identical content: hits cache
    await checker.findViolation [ "same.coffee" ]
    assert.equal evalCount, 1

    # Third check with different content: re-evaluates
    mockFs.readFileSync = -> "different content"
    await checker.findViolation [ "same.coffee" ]
    assert.equal evalCount, 2

  test "findViolation returns null when all files and rules are compliant", ->
    mockFs =
      existsSync: -> true
      readFileSync: -> "clean code"

    mockClient =
      checkRule: -> Promise.resolve issues: []

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: [ { id: "rule-1", title: "Rule 1" } ]

    violation = await checker.findViolation [ "clean.coffee" ]
    assert.equal violation, null

  test "findAllViolations collects all violations across all files and rules", ->
    mockFs =
      existsSync: -> true
      readFileSync: ( f ) -> "code #{ f }"

    mockClient =
      checkRule: ( content, file, rule ) ->
        if rule.id == "rule-flag"
          Promise.resolve issues: [ { line: 1, message: "Flagged #{ file }" } ]
        else
          Promise.resolve issues: []

    rules = [
      { id: "rule-pass", title: "Passing Rule" }
      { id: "rule-flag", title: "Flagging Rule" }
    ]

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: rules

    violations = await checker.findAllViolations [ "x.coffee", "y.coffee" ]
    assert.equal violations.length, 2
    assert.equal violations[ 0 ].file, "x.coffee"
    assert.equal violations[ 1 ].file, "y.coffee"

  test "evaluates rules with check.lint locally using AST without calling client", ->
    clientCalled = false
    mockClient =
      checkRule: ->
        clientCalled = true
        Promise.resolve issues: []

    mockFs =
      existsSync: -> true
      readFileSync: -> "longLine = \"" + ( "a".repeat 90 ) + "\""

    rule =
      id: "line-length"
      title: "Line Length"
      check:
        lint: "line-length"

    checker = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: [ rule ]
      cachePath: null

    violation = await checker.findViolation [ "long.coffee" ]
    assert violation?
    assert.equal violation.file, "long.coffee"
    assert.equal violation.rule.id, "line-length"
    assert.equal violation.issue.line, 1
    assert.equal clientCalled, false

  test "persists cache to disk and reloads on new checker instances", ->
    storedFiles = {}
    mockFs =
      existsSync: ( p ) -> storedFiles[ p ] != undefined
      readFileSync: ( p ) -> storedFiles[ p ] ? ""
      writeFileSync: ( p, content ) -> storedFiles[ p ] = content
      mkdirSync: -> null

    evalCount = 0
    mockClient =
      checkRule: ->
        evalCount++
        Promise.resolve issues: []

    rule = { id: "rule-1", title: "Rule 1" }
    storedFiles[ "test.coffee" ] = "some code"

    # Instance 1: evaluates and writes cache
    checker1 = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: [ rule ]
      cachePath: ".genie/coffee/audit/cache.json"

    await checker1.findViolation [ "test.coffee" ]
    assert.equal evalCount, 1
    assert storedFiles[ ".genie/coffee/audit/cache.json" ]?

    # Instance 2: reloads cache from mockFs, 0 client calls
    checker2 = new AuditChecker {},
      client: mockClient
      fs: mockFs
      rules: [ rule ]
      cachePath: ".genie/coffee/audit/cache.json"

    await checker2.findViolation [ "test.coffee" ]
    assert.equal evalCount, 1

]

