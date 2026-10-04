import M from "@dashkite/masonry"
import coffee from "@dashkite/masonry-coffee"
import T from "@dashkite/masonry-targets"
import { sh, exists } from "./helpers"
import lint from "./helpers/lint"
import fix from "./helpers/fix"
import AuditOrchestrator from "./helpers/audit-orchestrator"
import report from "./helpers/report"
import Options from "./helpers/options"
import installAgent from "./helpers/install-agent"

import cached from "./helpers/cached"

export default ( Genie ) ->

  { targets } = Options.get Genie

  Genie.define "coffee:build", "coffee:clean", M.start [
    T.glob targets
    M.read
    M.tr coffee
    M.extension ".js"
    T.write "build/${ build.preset }"
  ]

  # alias
  Genie.define "coffee", "coffee:build"

  Genie.on "build", "coffee:build"

  Genie.define "coffee:clean", "clean"

  Genie.define "coffee:lint", "coffee:build", M.start [
    T.glob targets
    cached "lint", [
      M.read
      M.tr coffee
      lint
    ]
    report
  ]

  Genie.define "coffee:lint:clean", ->
    sh "rm -rf .genie/coffee/lint"

  Genie.on "lint:clean", "coffee:lint:clean"

  Genie.define "coffee:lint:fix", M.start [
    T.glob targets
    M.read
    fix
  ]

  Genie.on "lint:fix", "coffee:lint:fix"

  Genie.define "coffee:audit", ->
    options = Options.get Genie
    orchestrator = new AuditOrchestrator { options..., fix: false }
    orchestrator.run()

  Genie.on "audit", "coffee:audit"

  Genie.define "coffee:audit:clean", ->
    sh "rm -rf .genie/coffee/audit"

  Genie.on "audit:clean", "coffee:audit:clean"

  Genie.define "coffee:audit:fix", [ "coffee:lint:fix" ], ( args... ) ->
    options = Options.get Genie
    advance = ( "advance" in args ) || ( "advance" in process.argv )
    orchestrator = new AuditOrchestrator { options..., advance }
    orchestrator.run()

  Genie.on "audit:fix", "coffee:audit:fix"

  Genie.define "coffee:audit:advance", [ "coffee:lint:fix" ], ->
    options = Options.get Genie
    orchestrator = new AuditOrchestrator { options..., advance: true }
    orchestrator.run()

  Genie.on "audit:advance", "coffee:audit:advance"

  Genie.define "coffee:audit:agent:install", ->
    installAgent()

  Genie.on "audit:agent:install", "coffee:audit:agent:install"

  Genie.define "coffee:test", "build", ->
    if await exists "build/node/test/index.js"
      sh "node
        --enable-source-maps
        --trace-warnings
        --unhandled-rejections=strict
        build/node/test/index.js"
    else
      console.warn "no tests defined"

  Genie.on "test", "coffee:test"

  Genie.on "lint", "coffee:lint"
