import * as Genie from "@dashkite/genie"
import preset from "@dashkite/genie-coffee"
import { sh } from "@dashkite/genie-coffee/helpers/index"

preset Genie

Genie.define "coffee:build", [], ->
  sh "scripts/build"

Genie.define "coffee:test", [], ->
  sh "scripts/test"
