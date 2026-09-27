import assert from "@dashkite/assert"
import { test, success } from "@dashkite/amen"
import print from "@dashkite/amen-console"

import initializer from "../src/"
import lintRulesTests from "./lint-rules"
import lintFixesTests from "./lint-fixes"

do ->

  print await test "Genie Coffee", [

    test "import"
    lintRulesTests
    lintFixesTests

  ]

  process.exit if success then 0 else 1
