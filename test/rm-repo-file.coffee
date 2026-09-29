import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import execa from "execa"

import rmRepoFileModule from "../../bin/rm-repo-file.js"
{ getRepoRoot, removeFile } = rmRepoFileModule

binScript = path.resolve __dirname, "../../bin/rm-repo-file.js"

export default test "rm-repo-file safe deletion", { targets: [ "#standard" ] }, [

  test "getRepoRoot discovers canonical repo root", ->
    root = getRepoRoot()
    assert.equal typeof root, "string"
    assert ( root.length > 0 )
    assert ( fs.existsSync path.join root, ".git" )

  test "removes a temporary file within the repository", ->
    repoRoot = getRepoRoot()
    tempFile = path.join repoRoot, ".genie-rm-test-#{ Date.now() }.tmp"
    fs.writeFileSync tempFile, "safe to delete", "utf8"
    assert ( fs.existsSync tempFile )

    removeFile repoRoot, tempFile
    assert ( ! fs.existsSync tempFile )

  test "skips non-existent target without throwing", ->
    repoRoot = getRepoRoot()
    missingFile = path.join repoRoot, "missing-file-#{ Date.now() }.tmp"
    removeFile repoRoot, missingFile

  test "rejects removing the repository root directory", ->
    repoRoot = getRepoRoot()
    errorThrown = false
    try
      removeFile repoRoot, repoRoot
    catch error
      errorThrown = true
      assert ( error.message.includes "Cannot remove repository root directory" )
    assert errorThrown

  test "rejects removing files outside the repository root", ->
    repoRoot = getRepoRoot()
    outsideFile = path.join os.tmpdir(), "outside-repo-#{ Date.now() }.tmp"
    fs.writeFileSync outsideFile, "outside", "utf8"
    try
      errorThrown = false
      try
        removeFile repoRoot, outsideFile
      catch error
        errorThrown = true
        assert ( error.message.includes "outside the repository root" )
      assert errorThrown
    finally
      fs.rmSync outsideFile, force: true

  test "rejects removing files inside .git directory", ->
    repoRoot = getRepoRoot()
    gitFile = path.join repoRoot, ".git", "mock-file-#{ Date.now() }.tmp"
    fs.writeFileSync gitFile, "mock", "utf8"
    try
      errorThrown = false
      try
        removeFile repoRoot, gitFile
      catch error
        errorThrown = true
        assert ( error.message.includes "Cannot remove Git metadata" )
      assert errorThrown
    finally
      fs.rmSync gitFile, force: true

  test "CLI execution succeeds within repo and fails with exit code 1 outside repo", ->
    repoRoot = getRepoRoot()
    target = path.join repoRoot, ".genie-cli-rm-test-#{ Date.now() }.tmp"
    fs.writeFileSync target, "cli delete", "utf8"

    # Valid in-repo deletion
    result = await execa "node", [ binScript, target ]
    assert.equal result.exitCode, 0
    assert ( ! fs.existsSync target )

    # Out-of-bounds rejection via CLI
    outside = path.join os.tmpdir(), "cli-outside-#{ Date.now() }.tmp"
    fs.writeFileSync outside, "outside", "utf8"
    try
      errorCaught = false
      try
        await execa "node", [ binScript, outside ]
      catch cliError
        errorCaught = true
        assert.equal cliError.exitCode, 1
        assert ( cliError.stderr.includes "outside the repository root" )
      assert errorCaught
    finally
      fs.rmSync outside, force: true

]
