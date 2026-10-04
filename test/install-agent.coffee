import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import fs from "node:fs"
import path from "node:path"
import os from "node:os"

import {
  findAncestorWithAgents
  installAgentProfile
  updateSettingsPermissions
  installAgent
} from "../src/helpers/install-agent"

export default test "install-agent helper", { targets: [ "#standard" ] }, [

  test "findAncestorWithAgents finds nearest directory containing .agents", ->
    tempRoot = path.join os.tmpdir(), "genie-ancestor-test-#{ Date.now() }"
    subDir = path.join tempRoot, "nested", "level2"
    agentsDir = path.join tempRoot, ".agents"

    try
      fs.mkdirSync subDir, recursive: true
      fs.mkdirSync agentsDir, recursive: true

      found = findAncestorWithAgents subDir
      assert.equal found, tempRoot
    finally
      fs.rmSync tempRoot, recursive: true, force: true

  test "installAgentProfile writes audit-fix.md with expected tools and policies", ->
    tempRoot = path.join os.tmpdir(), "genie-profile-test-#{ Date.now() }"
    try
      fs.mkdirSync tempRoot, recursive: true
      profilePath = installAgentProfile tempRoot

      assert ( fs.existsSync profilePath )
      content = fs.readFileSync profilePath, "utf8"
      assert ( content.includes "name: audit-fix" )
      assert ( content.includes "inheritMcp: true" )
      assert ( content.includes "commandExecutionPolicy: auto" )
      assert ( content.includes "view_file" )
      assert ( content.includes "run_command" )
      assert ( content.includes "Refactoring Scope & Discipline:" )
      assert ( content.includes "For project scope:" )
    finally
      fs.rmSync tempRoot, recursive: true, force: true

  test "updateSettingsPermissions adds required permissions idempotently", ->
    tempRoot = path.join os.tmpdir(), "genie-settings-test-#{ Date.now() }"
    settingsPath = path.join tempRoot, ".gemini", "settings.json"

    try
      fs.mkdirSync path.dirname( settingsPath ), recursive: true
      initial =
        permissions:
          allow: [ "command(ls)" ]

      fs.writeFileSync settingsPath, JSON.stringify( initial ), "utf8"

      updateSettingsPermissions settingsPath
      data = JSON.parse fs.readFileSync settingsPath, "utf8"

      assert ( data.permissions.allow.includes "command(npx rm-repo-file)" )
      assert ( data.permissions.allow.includes "command(pnpm test)" )
      assert ( data.permissions.allow.includes "command(git status)" )
      assert ( data.permissions.allow.includes "mcp(safe_fs/*)" )
      assert ( data.permissions.allow.includes "command(ls)" )

      # Test idempotency
      updateSettingsPermissions settingsPath
      data2 = JSON.parse fs.readFileSync settingsPath, "utf8"
      rmFilter = ( p ) -> p == "command(npx rm-repo-file)"
      rmCount = ( data2.permissions.allow.filter rmFilter ).length
      assert.equal rmCount, 1
    finally
      fs.rmSync tempRoot, recursive: true, force: true

  test "installAgent wires both agent profile and peer .gemini settings", ->
    tempRoot = path.join os.tmpdir(), "genie-install-test-#{ Date.now() }"
    nestedDir = path.join tempRoot, "src", "sub"
    try
      fs.mkdirSync ( path.join tempRoot, ".agents" ), recursive: true
      fs.mkdirSync nestedDir, recursive: true

      result = installAgent cwd: nestedDir
      assert.equal result.projectRoot, tempRoot

      assert ( fs.existsSync result.agentProfile )
      assert ( fs.existsSync result.localSettings )

      localData = JSON.parse fs.readFileSync result.localSettings, "utf8"
      hasRm = localData.permissions.allow.includes "command(npx rm-repo-file)"
      assert hasRm
      assert ( localData.permissions.allow.includes "command(pnpm test)" )
    finally
      fs.rmSync tempRoot, recursive: true, force: true

]
