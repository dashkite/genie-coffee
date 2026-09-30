import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"
import { execSync } from "node:child_process"
import { getRepoStateHash } from "../src/helpers/repo-state"

export default test "Repository State Hashing", { targets: [ "#standard" ] }, [

  test "returns a valid 40-character sha for the current repository", ->
    hash = getRepoStateHash()
    assert.equal typeof hash, "string"
    assert.equal hash.length, 40
    assert ( /^[0-9a-f]{40}$/.test hash )

  test "detects newly created untracked files and reverts when removed", ->
    testFile = path.resolve "temp_untracked_test_file.coffee"
    initialHash = getRepoStateHash()
    try
      fs.writeFileSync testFile, "# untracked content\n", "utf8"
      modifiedHash = getRepoStateHash()
      assert.notEqual modifiedHash, initialHash
    finally
      if fs.existsSync testFile
        fs.unlinkSync testFile
    revertedHash = getRepoStateHash()
    assert.equal revertedHash, initialHash

  test "detects file deletions", ->
    testFile = path.resolve "temp_file_for_deletion.coffee"
    try
      fs.writeFileSync testFile, "initial = true\n", "utf8"
      hashWithFile = getRepoStateHash()
      fs.unlinkSync testFile
      hashWithoutFile = getRepoStateHash()
      assert.notEqual hashWithFile, hashWithoutFile
    finally
      if fs.existsSync testFile
        fs.unlinkSync testFile

  test "ignores changes to files matched by .gitignore", ->
    ignoredFile = path.resolve "build", "temporary_ignored_file.tmp"
    initialHash = getRepoStateHash()
    try
      fs.mkdirSync ( path.dirname ignoredFile ), recursive: true
      fs.writeFileSync ignoredFile, "ignored data", "utf8"
      hashWithIgnored = getRepoStateHash()
      assert.equal hashWithIgnored, initialHash
    finally
      if fs.existsSync ignoredFile
        fs.unlinkSync ignoredFile

]
