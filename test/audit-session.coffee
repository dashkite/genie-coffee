import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditSession } from "../src/helpers/audit-session"

export default test "Audit Session Process Lifecycle & NDJSON", { targets: [ "#standard" ] }, [

  test "initializes with clean session state", ->
    session = new AuditSession
    assert.equal session.turns, 0
    assert.equal session.tokens, 0
    assert.equal session.duration, 0
    assert.equal session.child, null

  test "parses successful result events and accumulates session metrics", ->
    session = new AuditSession
    resolved = null
    session.pendingTurn =
      resolve: ( res ) -> resolved = res
      reject: ( err ) -> throw err

    sampleResult =
      event: "result"
      result:
        status: "SUCCESS"
        response: "<issue line=\"1\"><message>Violation</message></issue>"
        duration_seconds: 1.2
        usage:
          input_tokens: 60
          output_tokens: 15
          total_tokens: 75

    session._handleEvent sampleResult

    assert resolved?
    assert.equal resolved.response, "<issue line=\"1\"><message>Violation</message></issue>"
    assert.equal resolved.tokens, 75
    assert.equal resolved.duration, 1.2
    assert.equal session.turns, 1
    assert.equal session.tokens, 75
    assert.equal session.duration, 1.2

    # Second turn with cumulative total_tokens
    session.pendingTurn =
      resolve: ( res ) -> resolved = res
      reject: ( err ) -> throw err

    sampleResult2 =
      event: "result"
      result:
        status: "SUCCESS"
        response: "[]"
        duration_seconds: 0.8
        usage:
          input_tokens: 100
          output_tokens: 20
          total_tokens: 120

    session._handleEvent sampleResult2
    assert.equal resolved.tokens, 45
    assert.equal session.turns, 2
    assert.equal session.tokens, 120
    assert.equal session.duration, 2.0

  test "rejects when result status is ERROR", ->
    session = new AuditSession
    rejectedError = null
    session.pendingTurn =
      resolve: -> null
      reject: ( err ) -> rejectedError = err

    errorResult =
      event: "result"
      result:
        status: "ERROR"
        error: "Quota exceeded"

    session._handleEvent errorResult
    assert rejectedError?
    assert.equal rejectedError.message, "Quota exceeded"
    assert.equal session.turns, 0
    assert.equal session.tokens, 0

  test "throws if send is called without a prompt", ->
    session = new AuditSession
    threw = false
    try
      await session.send null
    catch err
      threw = true
      assert.equal ( err.message.includes "no prompt provided" ), true
    assert threw

]
