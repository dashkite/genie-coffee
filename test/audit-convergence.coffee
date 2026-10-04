import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import {
  AuditOrchestrator
  evaluateConvergence
  resolvePendingEscalationPath
  readPendingEscalation
  savePendingEscalation
  clearPendingEscalation
} from "../src/helpers/audit-orchestrator"
import { AuditCache } from "../src/helpers/audit-cache"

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

  test "savePendingEscalation and readPendingEscalation persist and read marker cleanly", ->
    tempFile = path.join os.tmpdir(), "genie-pending-test-#{ Date.now() }.json"
    data =
      file: "src/helpers/audit-orchestrator.coffee"
      ruleId: "c-style-execution"
      ruleTitle: "Function Invocation and Parentheses"
      line: 83
      hash: "d0186ca618a2ce326bfa17a7ca50076b701308e2"
      message: "Unparenthesized multiline argument"
    try
      savePendingEscalation tempFile, data
      readBack = readPendingEscalation tempFile
      assert.equal readBack.file, data.file
      assert.equal readBack.ruleId, data.ruleId
      assert.equal readBack.line, 83
      clearPendingEscalation tempFile
      assert.equal ( readPendingEscalation tempFile ), null
    finally
      clearPendingEscalation tempFile

  test "AuditOrchestrator advance consumes pending escalation marker and marks clean in cache", ->
    tempDir = fs.mkdtempSync path.join os.tmpdir(), "genie-advance-test-"
    tempCache = path.join tempDir, "cache.json"
    escalationPath = resolvePendingEscalationPath()
    testHash = "aabbccddeeff00112233"
    testRule = "test-rule-id"

    # Pre-populate cache with a violation
    cache = new AuditCache cachePath: tempCache
    await cache.set testHash, testRule, [ line: 5, message: "Violation" ]
    assert.equal ( cache.get testHash, testRule ).length, 1

    # Save pending escalation marker
    savePendingEscalation escalationPath,
      file: "test.coffee"
      ruleId: testRule
      hash: testHash
      line: 5
      message: "Escalated issue"

    try
      options =
        audit:
          cachePath: tempCache
        targets: {}
        advance: true
        fix: true

      orchestrator = new AuditOrchestrator options
      await orchestrator.run()

      # Marker should be consumed and removed
      assert.equal ( readPendingEscalation escalationPath ), null

      # Cache should now have empty violations for that hash
      reloadedCache = new AuditCache cachePath: tempCache
      await reloadedCache.load()
      assert.equal ( reloadedCache.get testHash, testRule ).length, 0
    finally
      clearPendingEscalation escalationPath
      try
        fs.rmSync tempDir, recursive: true, force: true
      catch err
        # ignore cleanup errors

]
