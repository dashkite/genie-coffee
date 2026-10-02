import * as Genie from "@dashkite/genie"
import M from "@dashkite/masonry"
import coffee from "@dashkite/masonry-coffee"
import T from "@dashkite/masonry-targets"

import { sh } from "@dashkite/genie-coffee/helpers/index"
import lint from "@dashkite/genie-coffee/helpers/lint"
import fix from "@dashkite/genie-coffee/helpers/fix"
import AuditOrchestrator from "@dashkite/genie-coffee/helpers/audit-orchestrator"
import report from "@dashkite/genie-coffee/helpers/report"
import Options from "@dashkite/genie-coffee/helpers/options"
import installAgent from "@dashkite/genie-coffee/helpers/install-agent"
import cached from "@dashkite/genie-coffee/helpers/cached"

options = Options.get Genie

# Default to node targets for genie-coffee
targets = options.targets ? {}
if targets.node?
  targets = node: targets.node
else if ! ( targets.node? || targets.browser? )
  targets =
    node: [
      glob: [
        "src/**/*.coffee"
        "test/**/*.coffee"
      ]
    ]

# Lint tasks
Genie.define "coffee:lint", M.start [
  T.glob targets
  cached "lint", [
    M.read
    M.tr coffee
    lint
  ]
  report
]

Genie.on "lint", "coffee:lint"

Genie.define "coffee:lint:clean", ->
  sh "rm -rf .genie/coffee/lint"

Genie.on "lint:clean", "coffee:lint:clean"

Genie.define "coffee:lint:fix", M.start [
  T.glob targets
  M.read
  fix
]

Genie.on "lint:fix", "coffee:lint:fix"

# Audit tasks
Genie.define "coffee:audit", ->
  opts = Options.get Genie
  orchestrator = new AuditOrchestrator { opts..., fix: false }
  orchestrator.run()

Genie.on "audit", "coffee:audit"

Genie.define "coffee:audit:clean", ->
  sh "rm -rf .genie/coffee/audit"

Genie.on "audit:clean", "coffee:audit:clean"

Genie.define "coffee:audit:fix", [ "coffee:lint:fix" ], ->
  opts = Options.get Genie
  orchestrator = new AuditOrchestrator opts
  orchestrator.run()

Genie.on "audit:fix", "coffee:audit:fix"

Genie.define "coffee:audit:agent:install", ->
  installAgent()

Genie.on "audit:agent:install", "coffee:audit:agent:install"
