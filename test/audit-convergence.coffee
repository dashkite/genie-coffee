import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  AuditOrchestrator
  evaluateConvergence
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

      escalation = await orchestrator.recordEscalation tempFile, rule, { line: 1 }, "Test escalation"
      assert.equal escalation.file, tempFile
      assert.equal escalation.ruleId, "test-rule"
      assert.equal orchestrator.escalations.length, 1

      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get hash, "test-rule" ).length, 0

      logEntries = readEscalations resolveEscalationsPath()
      matching = logEntries.find ( e ) -> e.file == tempFile && e.ruleId == "test-rule"
      assert.notEqual matching, undefined
      assert.equal matching.message, "Test escalation"
    finally
      clearEscalations resolveEscalationsPath()
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

]
