import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import print from "@dashkite/amen-console"

import initializer from "../src/"
import lintRulesTests from "./lint-rules"
import lintFixesTests from "./lint-fixes"
import rulesBehaviorsTests from "./rules-behaviors"
import auditRulesTests from "./audit-rules"
import reportAndCacheTests from "./report-and-cache"
import rmRepoFileTests from "./rm-repo-file"
import installAgentTests from "./install-agent"
import repoStateTests from "./repo-state"
import agentSessionTests from "./agent-session"
import auditCacheTests from "./audit-cache"
import auditCheckerTests from "./audit-checker"
import auditConvergenceTests from "./audit-convergence"
import auditHelpersTests from "./audit-helpers"
import auditResponseTests from "./audit-response"
# import auditOrchestratorTests from "./audit-orchestrator"

do ->

  activeTargets =
    if process.env.GENIE_COFFEE_AUDIT?
      [ "#standard" ]
    else if process.env.targets?
      ( process.env.targets.split /\s+/ ).map ( t ) ->
        if t.startsWith "#" then t else "##{ t }"
    else
      [ "#standard" ]

  suite = test "Genie Coffee", { active: activeTargets }, [

    test "import", { targets: [ "#standard", "#lint" ] }, ->
      assert.equal typeof initializer, "function"

    repoStateTests
    agentSessionTests
    auditCacheTests
    auditCheckerTests
    auditConvergenceTests
    auditHelpersTests
    auditResponseTests
    # auditOrchestratorTests
    lintRulesTests
    lintFixesTests
    rulesBehaviorsTests
    reportAndCacheTests
    auditRulesTests
    rmRepoFileTests
    installAgentTests

  ]

  print suite
