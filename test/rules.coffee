import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"

import { checkCustomRules, checkBlockRules } from "../src/helpers/lint"
import { fix } from "../src/helpers/fix"

export default test "Custom Lint and Block Rules", [

  test "forbidden-unless flags unless keyword outside strings and comments", ->
    violations = checkCustomRules [ "doSomething() if ! valid", "unless match?" ]
    unlessViolations = violations.filter ( v ) -> v.code == "forbidden-unless"
    assert.equal unlessViolations.length, 1
    assert.equal unlessViolations[ 0 ].line, 2

    cleanStrings = checkCustomRules [
      'text = "do not touch unless in string"'
      '# comment mentioning unless is okay'
    ]
    assert.equal cleanStrings.length, 0

  test "forbidden-unless auto-fixes unless to if !", ->
    tempFile = path.join os.tmpdir(), "genie-coffee-test-#{ Date.now() }.coffee"
    try
      context =
        source: path: tempFile
        input: "unless match?\n  doSomething()"
      
      result = fix context
      assert.equal result.input, "if ! match?\n  doSomething()"
    finally
      fs.rmSync tempFile, force: true

  test "multiline-anonymous-combinator flags multiline combinator callbacks", ->
    multilineSample = [
      "items.map ( item ) ->"
      "  item.id"
    ]
    violations = checkCustomRules multilineSample
    assert.equal violations.length, 1
    assert.equal violations[ 0 ].code, "multiline-anonymous-combinator"

  test "multiline-anonymous-combinator allows concise 1-liners and non-invocations", ->
    oneLiners = [
      "ids = items.map ( item ) -> item.id"
      "active = users.filter ( u ) => u.active"
      "options.map = ->"
    ]
    violations = checkCustomRules oneLiners
    assert.equal violations.length, 0

  test "redundant-return-await flags explicit return await", ->
    violations = checkCustomRules [ "return await api.get \"/data\"" ]
    awaitViolations = violations.filter ( v ) -> v.code == "redundant-return-await"
    assert.equal awaitViolations.length, 1

  test "redundant-return-await flags implicit await at end of function", ->
    badAwait = [
      "fetchData = ->"
      "  await api.get '/data'"
    ]
    violations = checkBlockRules badAwait
    assert.equal violations.length, 1
    assert.equal violations[ 0 ].code, "redundant-return-await"

    goodAwait = [
      "fetchData = ->"
      "  data = await api.get '/data'"
      "  data.items"
    ]
    cleanViolations = checkBlockRules goodAwait
    assert.equal cleanViolations.length, 0

  test "incidental-comprehension-return flags trailing for loop missing return", ->
    badLoop = [
      "processItems = ( items ) ->"
      "  for item in items"
      "    process item"
    ]
    violations = checkBlockRules badLoop
    assert.equal violations.length, 1
    assert.equal violations[ 0 ].code, "incidental-comprehension-return"

  test "incidental-comprehension-return allows for loop followed by explicit return", ->
    goodLoop = [
      "processItems = ( items ) ->"
      "  for item in items"
      "    process item"
      "  return"
    ]
    violations = checkBlockRules goodLoop
    assert.equal violations.length, 0

]
