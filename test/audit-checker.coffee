import fs from "node:fs/promises"
import path from "node:path"
import os from "node:os"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditChecker } from "../src/helpers/audit-checker"
import { AuditCache } from "../src/helpers/audit-cache"
import { rulesConfig as auditRules } from "../src/helpers/audit"

# Pure AST-evaluable subset of audit rules for fast unit testing
lintAuditRules = auditRules.filter ( r ) -> r.check?.lint?

export default test "Audit Checker Traversal & Rule Evaluation", { targets: [ "#standard" ] }, [

  test "findFileViolation detects AST lint rule violation in file", ->
    tempDir = await fs.mkdtemp path.join os.tmpdir(), "genie-checker-test-"
    testFile = path.join tempDir, "sample.coffee"
    cacheFile = path.join tempDir, "cache.json"

    # CoffeeScript with synchronous fs call (violates avoid-sync-fs)
    code = "import fs from 'node:fs'\nx = fs.readFileSync 'foo.txt', 'utf8'\n"
    await fs.writeFile testFile, code, "utf8"

    try
      cache = new AuditCache cachePath: cacheFile
      checker = new AuditChecker cache: cache, rules: lintAuditRules

      violation = await checker.findFileViolation testFile
      assert violation?
      assert.equal violation.file, testFile
      assert.equal ( violation.issues.length > 0 ), true

      # Clean file passes with 0 violations
      cleanFile = path.join tempDir, "clean.coffee"
      await fs.writeFile cleanFile, "x = 1\ny = 2\n", "utf8"
      cleanViolation = await checker.findFileViolation cleanFile
      assert.equal cleanViolation, null

      checker.close()
    finally
      await fs.rm tempDir, recursive: true, force: true

  test "findAllViolations collects violations across multiple files", ->
    tempDir = await fs.mkdtemp path.join os.tmpdir(), "genie-checker-multi-"
    fileA = path.join tempDir, "a.coffee"
    fileB = path.join tempDir, "b.coffee"
    cacheFile = path.join tempDir, "cache.json"

    await fs.writeFile fileA, "import fs from 'node:fs'\nx = fs.readFileSync 'a.txt'\n", "utf8"
    await fs.writeFile fileB, "foo( 1, 2 )\n", "utf8"

    try
      cache = new AuditCache cachePath: cacheFile
      checker = new AuditChecker cache: cache, rules: lintAuditRules

      violations = await checker.findAllViolations [ fileA, fileB ]
      assert.equal ( violations.length >= 2 ), true

      filesWithViolations = violations.map ( v ) -> v.file
      assert ( filesWithViolations.includes fileA )
      assert ( filesWithViolations.includes fileB )

      checker.close()
    finally
      await fs.rm tempDir, recursive: true, force: true

  test "uses cache to avoid re-evaluating unchanged files", ->
    tempDir = await fs.mkdtemp path.join os.tmpdir(), "genie-checker-cache-"
    testFile = path.join tempDir, "cached.coffee"
    cacheFile = path.join tempDir, "cache.json"

    await fs.writeFile testFile, "foo( 1, 2 )\n", "utf8"

    try
      cache = new AuditCache cachePath: cacheFile
      checker = new AuditChecker cache: cache, rules: lintAuditRules

      checkedCount = 0
      cachedCount = 0
      onCheck = ( file, title, rule, isCached ) ->
        if isCached then cachedCount++ else checkedCount++

      # Pass 1: uncached
      await checker.findFileViolation testFile, onCheck
      assert ( checkedCount > 0 )
      assert.equal cachedCount, 0

      # Pass 2: should be served from cache
      checkedCount = 0
      cachedCount = 0
      await checker.findFileViolation testFile, onCheck
      assert ( cachedCount > 0 )

      checker.close()
    finally
      await fs.rm tempDir, recursive: true, force: true

]
