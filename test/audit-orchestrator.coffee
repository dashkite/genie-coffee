import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditOrchestrator } from "../src/helpers/audit-orchestrator"
import Options from "../src/helpers/options"

mockFs =
  existsSync: -> true
  readFileSync: -> "sample = 1"

export default test "Audit Orchestrator Convergence & Quiescence", { targets: [ "#standard" ] }, [

  test "terminates with clean-pass when no issues exist", ->
    client =
      checkRule: ( code, file, rule ) -> Promise.resolve issues: []
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 100
      turns: 10

    mockPath =
      glob: -> Promise.resolve [ "src/clean.coffee" ]

    hashes = [ "hash000000000000000000000000000000000001" ]
    getRepoStateHash = -> hashes[ 0 ]

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFs
      client: client
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-1", title: "Rule 1" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "clean-pass"
    assert.equal summary.fixCount, 0
    assert.equal summary.totalPasses, 1
    assert.equal summary.tokens, 100
    assert.equal summary.turns, 10

  test "fixes single issue and reaches clean-pass on next iteration", ->
    passCount = 0
    client =
      checkRule: ( code, file, rule ) ->
        passCount++
        if passCount == 1
          Promise.resolve issues: [ { line: 1, message: "Violation" } ]
        else
          Promise.resolve issues: []
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 200
      turns: 2

    mockPath =
      glob: -> Promise.resolve [ "src/app.coffee" ]

    hashes = [
      "hash000000000000000000000000000000000001"
      "hash000000000000000000000000000000000002"
    ]
    hashIndex = 0
    getRepoStateHash = -> hashes[ hashIndex ]

    fileContent = "unfixed = true"
    mockFsLocal =
      existsSync: -> true
      readFileSync: -> fileContent

    runFixCount = 0
    mockFixer =
      fix: ->
        runFixCount++
        hashIndex = 1
        fileContent = "fixed = true"
        Promise.resolve()

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFsLocal
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-1", title: "Rule 1" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "clean-pass"
    assert.equal summary.fixCount, 1
    assert.equal runFixCount, 1
    assert.equal summary.totalPasses, 2

  test "detects zero-delta quiescence when fix produces no change", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 5, message: "Unfixable issue" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 50
      turns: 1

    mockPath =
      glob: -> Promise.resolve [ "src/stuck.coffee" ]

    getRepoStateHash = -> "hash000000000000000000000000000000000001"

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFs
      client: client
      fixer: fix: -> Promise.resolve()
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "stubborn-rule", title: "Stubborn Rule" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "quiescence-zero-delta"
    assert.equal summary.fixCount, 1
    assert summary.unresolvedIssue?
    assert.equal summary.unresolvedIssue.file, "src/stuck.coffee"
    assert.equal summary.unresolvedIssue.rule, "Stubborn Rule"

  test "detects cyclic quiescence when repository returns to seen state", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 1, message: "Oscillating issue" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 100
      turns: 2

    mockPath =
      glob: -> Promise.resolve [ "src/cycle.coffee" ]

    hashes = [
      "hash00000000000000000000000000000000000A"
      "hash00000000000000000000000000000000000B"
      "hash00000000000000000000000000000000000A"
    ]
    hashIndex = 0
    getRepoStateHash = -> hashes[ hashIndex ]

    mockFixer =
      fix: ->
        hashIndex++
        Promise.resolve()

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFs
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-a", title: "Rule A" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "quiescence-cycle"
    assert.equal summary.fixCount, 2
    assert summary.unresolvedIssue?

  test "terminates when maximum fix passes threshold is exceeded", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 1, message: "Infinite issue" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 50
      turns: 1

    mockPath =
      glob: -> Promise.resolve [ "src/infinite.coffee" ]

    hashCounter = 0
    getRepoStateHash = -> "hash_pass_#{ hashCounter }"

    mockFixer =
      fix: ->
        hashCounter++
        Promise.resolve()

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
      audit: max: iterations: 3
    }, {
      fs: mockFs
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-x", title: "Rule X" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "max-passes"
    assert.equal summary.fixCount, 3

  test "terminates when token budget threshold is exceeded", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 1, message: "Issue" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 600000
      turns: 5

    mockPath =
      glob: -> Promise.resolve [ "src/expensive.coffee" ]

    getRepoStateHash = -> "hash_exp"

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
      audit: max: tokens: 500000
    }, {
      fs: mockFs
      client: client
      fixer: fix: -> Promise.resolve()
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-exp", title: "Rule Expensive" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "token-budget"
    assert.equal summary.fixCount, 0

  test "explicit override of single threshold ignores unspecified default caps", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 1, message: "Issue" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 900000 # exceeds default 500k, but should NOT terminate because only iterations is overridden
      turns: 1

    mockPath =
      glob: -> Promise.resolve [ "src/override.coffee" ]

    hashCounter = 0
    getRepoStateHash = -> "hash_pass_#{ hashCounter }"

    mockFixer =
      fix: ->
        hashCounter++
        Promise.resolve()

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
      audit: max: iterations: 2
    }, {
      fs: mockFs
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-o", title: "Rule O" } ]
    }

    summary = await orchestrator.run()
    assert.equal summary.exitReason, "max-passes"
    assert.equal summary.fixCount, 2

  test "handles file decomposition and dynamically re-globs new files", ->
    currentFiles = [ "src/monolith.coffee" ]
    checkedFiles = []

    mockPath =
      glob: -> Promise.resolve [ currentFiles... ]

    mockFsDynamic =
      existsSync: ( f ) -> currentFiles.includes f
      readFileSync: ( f ) -> "# content of #{ f }"

    client =
      checkRule: ( code, file, rule ) ->
        checkedFiles.push file
        if file == "src/monolith.coffee"
          Promise.resolve issues: [ { line: 1, message: "Too large, split" } ]
        else
          Promise.resolve issues: []
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 100
      turns: 2

    hashes = [ "hash_before_split", "hash_after_split" ]
    hashIndex = 0
    getRepoStateHash = -> hashes[ hashIndex ]

    mockFixer =
      fix: ( f, r, i ) ->
        hashIndex = 1
        currentFiles = [ "src/part-a.coffee", "src/part-b.coffee" ]
        Promise.resolve()

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFsDynamic
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-decompose", title: "Single Responsibility" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "clean-pass"
    assert.equal summary.fixCount, 1
    assert.equal ( checkedFiles.includes "src/monolith.coffee" ), true
    assert.equal ( checkedFiles.includes "src/part-a.coffee" ), true
    assert.equal ( checkedFiles.includes "src/part-b.coffee" ), true

  test "terminates with fix-error when agent execution fails instead of declaring quiescence", ->
    client =
      checkRule: -> Promise.resolve issues: [ { line: 15, message: "Line too long" } ]
      recycle: -> Promise.resolve()
      close: -> Promise.resolve()
      tokens: 50
      turns: 1

    mockPath =
      glob: -> Promise.resolve [ "src/error.coffee" ]

    getRepoStateHash = -> "hash_unmodified"

    mockFixer =
      fix: -> Promise.reject new Error "API process crashed"

    orchestrator = new AuditOrchestrator {
      targets: node: [ { glob: [ "src/**/*.coffee" ] } ]
    }, {
      fs: mockFs
      client: client
      fixer: mockFixer
      Path: mockPath
      getRepoStateHash: getRepoStateHash
      rulesConfig: [ { id: "rule-line", title: "Line Length and Code Layout" } ]
    }

    summary = await orchestrator.run()

    assert.equal summary.exitReason, "fix-error"
    assert.notEqual summary.exitReason, "quiescence-zero-delta"
    assert.equal summary.unresolvedIssue.file, "src/error.coffee"
    assert.equal summary.unresolvedIssue.issue.line, 15
    assert.equal summary.unresolvedIssue.error, "API process crashed"

  test "Options.get with custom duration sets budget to Infinity in AuditOrchestrator", ->
    mockGenie =
      get: ( key ) ->
        if key == "coffee"
          audit: max: duration: 14400000
        else
          null

    options = Options.get mockGenie
    orchestrator = new AuditOrchestrator options

    assert.equal orchestrator.maxDuration, 14400000
    assert.equal orchestrator.budget, Infinity
    assert.equal orchestrator.maxPasses, Infinity

]

