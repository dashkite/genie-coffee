#!/usr/bin/env node

const { execSync } = require("node:child_process")
const fs = require("node:fs")
const path = require("node:path")

function getRepoRoot() {
  try {
    const root = execSync("git rev-parse --show-toplevel", {
      encoding: "utf8",
      stdio: [ "ignore", "pipe", "pipe" ]
    })
    const trimmed = root ? root.trim() : ""
    if (!trimmed) {
      throw new Error("git rev-parse returned empty string")
    }
    return fs.realpathSync(trimmed)
  } catch (error) {
    throw new Error(`Not inside a Git repository. Cannot safely remove repository files: ${error.message}`)
  }
}

function removeFile(repoRoot, targetPath) {
  const resolvedPath = path.resolve(process.cwd(), targetPath)
  if (!fs.existsSync(resolvedPath)) {
    console.warn(`rm-repo-file: Target does not exist, skipping: ${targetPath}`)
    return
  }

  const realTarget = fs.realpathSync(resolvedPath)

  if (realTarget === repoRoot) {
    throw new Error(`Safety violation: Cannot remove repository root directory: ${targetPath}`)
  }

  const relative = path.relative(repoRoot, realTarget)
  if (relative.startsWith("..") || path.isAbsolute(relative)) {
    throw new Error(`Safety violation: Target '${targetPath}' is outside the repository root '${repoRoot}'`)
  }

  const firstSegment = relative.split(path.sep)[0]
  if (firstSegment === ".git") {
    throw new Error(`Safety violation: Cannot remove Git metadata in '${targetPath}'`)
  }

  fs.rmSync(realTarget, { recursive: true, force: true })
  console.log(`Removed ${targetPath}`)
}

function main() {
  const args = process.argv.slice(2)
  if (args.length === 0) {
    console.error("Usage: rm-repo-file <file-or-dir> [additional-files...]")
    process.exit(1)
  }

  try {
    const repoRoot = getRepoRoot()
    for (const target of args) {
      removeFile(repoRoot, target)
    }
  } catch (error) {
    console.error(`rm-repo-file error: ${error.message}`)
    process.exit(1)
  }
}

if (require.main === module) {
  main()
}

module.exports = { getRepoRoot, removeFile, main }
