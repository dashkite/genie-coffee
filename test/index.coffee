import assert from "@dashkite/assert"
import { test, success } from "@dashkite/amen"
import print from "@dashkite/amen-console"

import initializer from "../src/"
import rulesTests from "./rules"

do ->

  print await test "Genie Coffee", [

    test "import"
    rulesTests

  ]

  process.exit if success then 0 else 1
