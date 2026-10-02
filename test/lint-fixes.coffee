import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"

import { fix } from "../src/helpers/fix"

testFix = ( input, expected ) ->
  tempFile = path.join os.tmpdir(), "genie-coffee-fix-#{ Date.now() }-#{ Math.random() }.coffee"
  try
    context =
      source: path: tempFile
      input: input
    result = fix context
    assert.equal result.input, expected
  finally
    fs.rmSync tempFile, force: true

export default test "Lint Fixes Automation", { targets: [ "#standard", "#lint" ] }, [

  test "english-operators auto-fixes symbolic equivalents and preserves strings/comments", ->
    testFix "a and b", "a && b"
    testFix "a or b", "a || b"
    testFix "not active", "!active"
    testFix "a is b", "a == b"
    testFix "a isnt b", "a != b"
    
    # Preserves strings and comments
    testFix "text = \"a and b or c is d\"", "text = \"a and b or c is d\""
    testFix "# comment with and, or, is", "# comment with and, or, is"

  test "forbidden-unless auto-fixes unless to if ! without space before identifier", ->
    testFix "value unless present", "value if !present"
    testFix "unless active\n  run()", "if !active\n  run()"
    testFix "unless ( a && b )", "if !( a && b )"

  test "negation-space removes space between ! and negated identifier or member", ->
    testFix "run() if ! ready", "run() if !ready"
    testFix "value = ! @active", "value = !@active"
    testFix "done = ! $ready", "done = !$ready"

  test "single-quotes auto-fixes single quotes to double quotes", ->
    testFix "name = 'dashkite'", "name = \"dashkite\""
    testFix "quote = 'it\\'s fine'", "quote = \"it's fine\""
    testFix "dialogue = 'he said \"hello\"'", "dialogue = \"he said \\\"hello\\\"\""
    testFix "literal = 'value is \\\#{notInterpolated}'", "literal = \"value is \\\#{notInterpolated}\""

  test "redundant-return-await auto-fixes explicit return await and branch awaits", ->
    testFix "fn = -> return await api.get \"/data\"", "fn = -> return api.get \"/data\""
    testFix "fn = -> await api.get \"/data\"", "fn = -> api.get \"/data\""

    condInput = """
      fetchData = ( cond ) ->
        if cond
          return await api.get "/a"
        else
          await api.get "/b"
    """
    condExpected = """
      fetchData = ( cond ) ->
        if cond
          return api.get "/a"
        else
          api.get "/b"
    """
    testFix condInput, condExpected

  test "compound fixes transform multiple rules cleanly on a single line", ->
    testFix "value unless active and ready", "value if !active && ready"
    testFix "unless a is b\n  return false", "if !a == b\n  return false"

]
