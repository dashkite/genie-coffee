import { execSync } from "node:child_process"
import fs from "node:fs"
import path from "node:path"

getRepoStateHash = ( cwd = process.cwd() ) ->
  try
    gitDirOutput = execSync "git rev-parse --git-dir",
      cwd: cwd
      encoding: "utf8"
      stdio: [ "ignore", "pipe", "ignore" ]
    gitDir = gitDirOutput.trim()
  catch error
    throw new Error "getRepoStateHash: directory '#{ cwd }' is not in a git repository"

  tempIndex = path.resolve cwd, gitDir, "temp_index_#{ Date.now() }_#{ process.pid }_#{ Math.random().toString( 36 ).slice 2 }"

  try
    env = Object.assign {}, process.env,
      GIT_INDEX_FILE: tempIndex

    execSync "git add -A",
      cwd: cwd
      env: env
      stdio: "ignore"

    hash = execSync "git write-tree",
      cwd: cwd
      env: env
      encoding: "utf8"
      stdio: [ "ignore", "pipe", "ignore" ]

    hash.trim()
  finally
    if fs.existsSync tempIndex
      try
        fs.unlinkSync tempIndex
      catch
        null

export {
  getRepoStateHash
}
export default getRepoStateHash
