import M from "@dashkite/masonry"
import coffee from "@dashkite/masonry-coffee"
import T from "@dashkite/masonry-targets"
import { sh, exists } from "./helpers/index"
import Options from "./helpers/options"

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

  Genie.define "coffee:test", "build", ->
    if await exists "build/node/test/index.js"
      await sh "node --enable-source-maps --trace-warnings --unhandled-rejections=strict build/node/test/index.js"
    else
      console.warn "no tests defined"

  Genie.on "test", "coffee:test"
