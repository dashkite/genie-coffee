import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import print from "@dashkite/amen-console"

import initializer from "../src/"
import lintRulesTests from "./lint-rules"
import lintFixesTests from "./lint-fixes"
import auditRulesTests from "./audit-rules"

do ->

  activeTargets =
    if process.env.targets?
      process.env.targets.split /\s+/
    else
      [ "standard" ]

  suite = test "Genie Coffee", { active: activeTargets }, [

    test "import", { targets: [ "standard", "lint" ] }, ->
      assert.equal typeof initializer, "function"

    lintRulesTests
    lintFixesTests
    auditRulesTests

  ]

  await print suite

