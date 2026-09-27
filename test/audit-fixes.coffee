import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"

import { auditFix, auditFixSource } from "../src/helpers/audit-fix"
import { checkSemanticRules } from "../src/helpers/audit"

export default test "Audit Fixes Automation", { targets: [ "audit" ] }, [

  test "removes superfluous defensive checks and leaves clean code",
    { wait: 180000 }, ->
      code = """
        fetchUser = ( id ) ->
          return null if ! id?
          return null if ! database?
          database.find id
      """
      fixed = await auditFixSource code, "user.coffee"
      assert ( ! fixed.includes "return null" )
      assert fixed.includes "database.find"

      remainingIssues = await checkSemanticRules fixed, "user.coffee"
      assert.equal remainingIssues.length, 0

  test "expands arbitrary abbreviations into descriptive names",
    { wait: 180000 }, ->
      code = """
        updateConfig = ( usr, cfg, cb ) ->
          el = getElement usr
          cb cfg, el
      """
      issues = [
        line: 1
        message: "No Arbitrary Abbreviations: Identify arbitrary variable or parameter abbreviations (such as usr, el, cb, cfg)."
      ]
      fixed = await auditFixSource code, "config.coffee", issues
      assert ( ! fixed.includes "usr" )
      assert ( ! fixed.includes "cfg" )

  test "executes in-place file remediation via auditFix context",
    { wait: 180000 }, ->
      tempFile = path.join os.tmpdir(), "genie-coffee-audit-fix-#{ Date.now() }.coffee"
      code = """
        fetchItem = ( key ) ->
          return null if ! key?
          store.get key
      """
      try
        fs.writeFileSync tempFile, code, "utf8"
        context =
          source: path: tempFile
          input: code
        result = await auditFix context
        fileOnDisk = fs.readFileSync tempFile, "utf8"
        assert.equal result.input, fileOnDisk
        assert ( ! fileOnDisk.includes "return null" )
      finally
        fs.rmSync tempFile, force: true

  test "remediates high-arity functions flagged by max-params lint warnings",
    { wait: 180000 }, ->
      code = """
        resolveSourceDiskPath = ( sourceUrl, destination, root, moduleGraph ) ->
          fileName = path.basename sourceUrl
          path.join destination, fileName
      """
      issues = [
        task: "lint"
        line: 1
        code: "max-params"
        message: "Function has too many parameters (4). Maximum allowed is 3."
      ]
      fixed = await auditFixSource code, "bundle.coffee", issues
      paramMatch = fixed.match /resolveSourceDiskPath\s*=\s*\((.*?)\)/
      assert paramMatch?
      params = paramMatch[ 1 ].split ","
      assert ( params.length <= 3 )

]
