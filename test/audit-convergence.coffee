import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { evaluateConvergence } from "../src/helpers/audit-orchestrator"

export default test "Audit Convergence State Machine", { targets: [ "#standard" ] }, [

  test "continues progression when a new unseen state hash is produced", ->
    seen = new Set [ "hash-0" ]
    result = evaluateConvergence seen, "hash-0", "hash-1"
    assert.equal result.action, "continue"
    assert.equal result.state, "hash-1"

  test "detects zero-delta quiescence when disk state is unchanged", ->
    seen = new Set [ "hash-0" ]
    result = evaluateConvergence seen, "hash-0", "hash-0"
    assert.equal result.action, "stop"
    assert.equal result.reason, "quiescence-zero-delta"

  test "detects cycle quiescence when returning to a previously seen state", ->
    seen = new Set [ "hash-0", "hash-1", "hash-2" ]
    result = evaluateConvergence seen, "hash-2", "hash-0"
    assert.equal result.action, "stop"
    assert.equal result.reason, "quiescence-cycle"

]
