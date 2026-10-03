import fs from "node:fs/promises"
import path from "node:path"
import os from "node:os"
import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditCache, computeContentHash, buildCacheKey } from "../src/helpers/audit-cache"

export default test "Audit Cache Management & Persistence", { targets: [ "#standard" ] }, [

  test "computeContentHash computes deterministic 40-character sha1", ->
    hash1 = computeContentHash "content A"
    hash2 = computeContentHash "content A"
    hash3 = computeContentHash "content B"
    assert.equal hash1.length, 40
    assert.equal hash1, hash2
    assert.notEqual hash1, hash3

  test "buildCacheKey formats hash and ruleId cleanly", ->
    key = buildCacheKey "abcd1234", "rule-one"
    assert.equal key, "abcd1234:rule-one"

  test "persists entries to disk and reloads cleanly without mocks", ->
    tempDir = await fs.mkdtemp path.join os.tmpdir(), "genie-cache-test-"
    cacheFile = path.join tempDir, "cache.json"

    try
      cache = new AuditCache cachePath: cacheFile
      await cache.load()

      assert.equal ( cache.has "hash1", "rule1" ), false
      assert.equal ( cache.get "hash1", "rule1" ), undefined

      sampleIssues = [ { line: 10, code: "rule1", message: "Error" } ]
      await cache.set "hash1", "rule1", sampleIssues

      assert.equal ( cache.has "hash1", "rule1" ), true
      assert.deepEqual ( cache.get "hash1", "rule1" ), sampleIssues

      # Verify physical file written
      raw = await fs.readFile cacheFile, "utf8"
      parsed = JSON.parse raw
      assert.deepEqual parsed[ "hash1:rule1" ], sampleIssues

      # Reload in a separate instance
      cache2 = new AuditCache cachePath: cacheFile
      await cache2.load()
      assert.equal ( cache2.has "hash1", "rule1" ), true
      assert.deepEqual ( cache2.get "hash1", "rule1" ), sampleIssues

      # Content modification produces a different hash and misses cache
      assert.equal ( cache2.has "hash2", "rule1" ), false
    finally
      await fs.rm tempDir, recursive: true, force: true

]
