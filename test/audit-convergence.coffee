import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  AuditOrchestrator
  evaluateConvergence
  handleFalsePositive
  resolveEscalationsPath
  readEscalations
  saveEscalations
  appendEscalation
  clearEscalations
} from "../src/helpers/audit-orchestrator"
import { AuditCache } from "../src/helpers/audit-cache"
import { computeContentHash } from "../src/helpers/audit-cache"

export default test "Audit Convergence State Machine", { targets: [ "#standard" ] }, [

  test "continues progression when a new unseen state hash is produced", ->
    seen = new Set [ "hash-0" ]
    result = evaluateConvergence seen, "hash-0", "hash-1"
    assert.equal result.action, "continue"
    assert.equal result.state, "hash-1"

  test "detects zero-delta quiescence when disk state is unchanged", ->
    seen = new Set [ "hash-0" ]
    result = evaluateConvergence seen, "hash-0", "hash-0"
    assert.equal result.action, "stop"
    assert.equal result.reason, "quiescence-zero-delta"

  test "detects cycle quiescence when returning to a previously seen state", ->
    seen = new Set [ "hash-0", "hash-1", "hash-2" ]
    result = evaluateConvergence seen, "hash-2", "hash-0"
    assert.equal result.action, "stop"
    assert.equal result.reason, "quiescence-cycle"

  test "appendEscalation and readEscalations accumulate log entries cleanly", ->
    tempFile = path.join os.tmpdir(), "genie-escalations-test-#{ Date.now() }.json"
    data1 =
      file: "src/foo.coffee"
      ruleId: "c-style-execution"
      ruleTitle: "Function Invocation and Parentheses"
      line: 83
      hash: "d0186ca618a2ce326bfa17a7ca50076b701308e2"
      message: "Unparenthesized multiline argument"
    data2 =
      file: "src/bar.coffee"
      ruleId: "function-length"
      ruleTitle: "Function Length"
      line: 12
      hash: "aabbccddeeff00112233"
      message: "Function length exceeds limit"
    try
      appendEscalation tempFile, data1
      appendEscalation tempFile, data2
      readBack = readEscalations tempFile
      assert.equal readBack.length, 2
      assert.equal readBack[ 0 ].file, data1.file
      assert.equal readBack[ 1 ].file, data2.file
      clearEscalations tempFile
      assert.equal ( readEscalations tempFile ).length, 0
    finally
      clearEscalations tempFile

  test "recordEscalation marks cache as resolved and logs escalation", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-record-escalation-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    hash = computeContentHash "x = 1\n"
    rule = { id: "test-rule", title: "Test Rule" }

    try
      orchestrator = new AuditOrchestrator
        audit:
          cachePath: tempCache
        targets: {}
        advance: true
        fix: true
        escalationsPath: tempEscalations

      escalation = await orchestrator.recordEscalation tempFile, rule, { line: 1 }, "Test escalation"
      assert.equal escalation.file, tempFile
      assert.equal escalation.ruleId, "test-rule"
      assert.equal orchestrator.escalations.length, 1

      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get hash, "test-rule" ).length, 0

      logEntries = readEscalations tempEscalations
      matching = logEntries.find ( e ) -> e.file == tempFile && e.ruleId == "test-rule"
      assert.notEqual matching, undefined
      assert.equal matching.message, "Test escalation"
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

  test "executeFixStep halts with action stop when advance is false and escalation is encountered", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-halt-test-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    rule = { id: "rule-1", title: "Rule 1" }
    violation =
      file: tempFile
      rule: rule
      issues: [ { line: 1, message: "Needs review", severity: "needs-review" } ]

    try
      orchestrator = new AuditOrchestrator
        audit: cachePath: tempCache
        targets: {}
        advance: false
        fix: true
        escalationsPath: tempEscalations

      result = await orchestrator.executeFixStep violation
      assert.equal result.action, "stop"
      assert.equal result.exitReason, "escalation-needs-review"
      assert.equal orchestrator.escalations.length, 1
      assert.equal orchestrator.fixCount, 0
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

  test "executeFixStep continues autonomously when advance is true and escalation is encountered", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-advance-test-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    rule = { id: "rule-1", title: "Rule 1" }
    violation =
      file: tempFile
      rule: rule
      issues: [ { line: 1, message: "Needs review", severity: "needs-review" } ]

    try
      orchestrator = new AuditOrchestrator
        audit: cachePath: tempCache
        targets: {}
        advance: true
        fix: true
        escalationsPath: tempEscalations

      result = await orchestrator.executeFixStep violation
      assert.equal result.action, "continue"
      assert.equal orchestrator.escalations.length, 1
      assert.equal orchestrator.fixCount, 0
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

  test "handleFalsePositive updates cache, continues autonomously, and does not record escalation", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-fp-test-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    hash = computeContentHash "x = 1\n"
    rule = { id: "rule-fp", title: "Rule False Positive" }

    try
      orchestrator = new AuditOrchestrator
        audit: cachePath: tempCache
        targets: {}
        advance: true
        fix: true
        escalationsPath: tempEscalations

      context =
        file: tempFile
        rule: rule
        ruleTitle: "Rule False Positive"
        issueList: [ { line: 1, message: "Sync fs used in build tool" } ]

      fpResult =
        type: "false-positive"
        status: "false-positive"
        line: 1
        message: "Legitimate sync fs call in build task"

      result = await handleFalsePositive orchestrator, context, fpResult
      assert.equal result.action, "continue"
      assert.equal orchestrator.escalations.length, 0
      assert.equal orchestrator.fixCount, 0

      # Verify cache was updated so checker will treat as resolved
      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get hash, "rule-fp" ).length, 0

      # Verify nothing written to escalations.json
      logEntries = readEscalations tempEscalations
      matching = logEntries.find ( e ) ->
        e.file == tempFile && e.ruleId == "rule-fp"
      assert.equal matching, undefined
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

  test "executeFixStep halts on fix error when advance is false", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-fix-error-halt-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    hash = computeContentHash "x = 1\n"
    rule = { id: "rule-err", title: "Rule Error" }
    violation =
      file: tempFile
      rule: rule
      issues: [ { line: 1, message: "Syntax violation" } ]

    try
      orchestrator = new AuditOrchestrator
        audit: cachePath: tempCache
        targets: {}
        advance: false
        fix: true
        escalationsPath: tempEscalations

      orchestrator.fixer =
        fix: ->
          throw new Error "Fixer attempted denied MCP tool: safe_fs/safe_find"

      result = await orchestrator.executeFixStep violation
      assert.equal result.action, "stop"
      assert.equal result.exitReason, "fix-error"
      assert.equal orchestrator.escalations.length, 1
      assert.equal orchestrator.fixCount, 0

      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get hash, "rule-err" ).length, 0

      logEntries = readEscalations tempEscalations
      matching = logEntries.find ( e ) ->
        e.file == tempFile && e.ruleId == "rule-err"
      assert.notEqual matching, undefined
      assert ( matching.message.includes "Fixer attempted denied MCP tool" )
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

  test "executeFixStep continues on fix error when advance is true", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-fix-error-adv-"
    tempCache = path.join tempDir, "cache.json"
    tempEscalations = path.join tempDir, "escalations.json"
    tempFile = path.join tempDir, "sample.coffee"
    fs.writeFileSync tempFile, "x = 1\n", "utf8"
    hash = computeContentHash "x = 1\n"
    rule = { id: "rule-err-adv", title: "Rule Error Advance" }
    violation =
      file: tempFile
      rule: rule
      issues: [ { line: 1, message: "Syntax violation" } ]

    try
      orchestrator = new AuditOrchestrator
        audit: cachePath: tempCache
        targets: {}
        advance: true
        fix: true
        escalationsPath: tempEscalations

      orchestrator.fixer =
        fix: ->
          throw new Error "Fixer attempted denied MCP tool: safe_fs/safe_find"

      result = await orchestrator.executeFixStep violation
      assert.equal result.action, "continue"
      assert.equal orchestrator.escalations.length, 1
      assert.equal orchestrator.fixCount, 0

      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get hash, "rule-err-adv" ).length, 0

      logEntries = readEscalations tempEscalations
      matching = logEntries.find ( e ) ->
        e.file == tempFile && e.ruleId == "rule-err-adv"
      assert.notEqual matching, undefined
      assert ( matching.message.includes "Fixer attempted denied MCP tool" )
    finally
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

]
