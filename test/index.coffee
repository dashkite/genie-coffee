import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import print from "@dashkite/amen-console"

import initializer from "../src/"
import lintRulesTests from "./lint-rules"
import lintFixesTests from "./lint-fixes"
import rulesBehaviorsTests from "./rules-behaviors"
import auditRulesTests from "./audit-rules"
import auditFixesTests from "./audit-fixes"
import reportAndCacheTests from "./report-and-cache"
import rmRepoFileTests from "./rm-repo-file"
import installAgentTests from "./install-agent"

do ->

  activeTargets =
    if process.env.targets?
      ( process.env.targets.split /\s+/ ).map ( t ) ->
        if t.startsWith "#" then t else "##{ t }"
    else
      [ "#standard" ]

  suite = test "Genie Coffee", { active: activeTargets }, [

    test "import", { targets: [ "#standard", "#lint" ] }, ->
      assert.equal typeof initializer, "function"

    lintRulesTests
    lintFixesTests
    rulesBehaviorsTests
    reportAndCacheTests
    auditRulesTests
    auditFixesTests
    rmRepoFileTests
    installAgentTests

  ]

  await print suite
