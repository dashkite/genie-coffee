import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import print from "@dashkite/amen-console"
import initializer from "../src/index"
import { exists, sh } from "../src/helpers/index"
import Options from "../src/helpers/options"

do ->

  suite = test "Genie Coffee", [

    test "Preset Export", ->
      assert.equal ( typeof initializer ), "function"

    test "Task Registration", ->
      defined = {}
      hooked = {}
      mockGenie =
        define: ( name, dependencies..., handler ) ->
          defined[ name ] = { dependencies, handler }
        on: ( event, task ) ->
          hooked[ event ] = task
        get: ( key ) ->
          targets: [ "node" ]

      initializer mockGenie

      expectedTasks = [
        "coffee:build"
        "coffee"
        "coffee:clean"
        "coffee:test"
      ]

      for name in expectedTasks
        assert ( defined[ name ]? ), "Task [ #{ name } ] should be defined"

      assert.equal hooked[ "build" ], "coffee:build"
      assert.equal hooked[ "test" ], "coffee:test"

    test "Options Helpers", ->
      mockGenie =
        get: ( key ) ->
          targets: [ "node" ]

      options = Options.get mockGenie
      assert ( Array.isArray options.targets?.node )

    test "Filesystem & Shell Helpers", [

      test "exists helper detects existing file", ->
        result = await exists "package.json"
        assert.equal result, true

      test "exists helper returns false for missing file", ->
        result = await exists "non-existent-file-xyz.txt"
        assert.equal result, false

      test "sh helper executes command", ->
        code = await sh "node -e 'process.exit(0)'"
        assert.equal code, 0

    ]

  ]

  print suite
