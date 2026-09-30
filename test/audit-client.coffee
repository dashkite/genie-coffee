import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { AuditClient } from "../src/helpers/audit-client"

class MockSession
  constructor: ->
    @turns = 0
    @tokens = 0
    @closed = false

  start: -> null

  send: ( prompt, metadata = {} ) ->
    @turns += 1
    @tokens += 50
    Promise.resolve
      response: """
        <issue task="audit" file="user.coffee" line="2" code="#{ metadata.ruleCode ? 'test' }" severity="warn">
          <message>Violation</message>
        </issue>
      """
      tokens: 50
      usage: total_tokens: 50
      duration: 0.1

  close: ->
    @closed = true
    Promise.resolve()

class HeavyMockSession extends MockSession
  send: ( prompt, metadata = {} ) ->
    @turns += 1
    @tokens += 600
    Promise.resolve
      response: "<!-- clean -->"
      tokens: 600
      usage: total_tokens: 600
      duration: 0.2

export default test "Audit Client Streaming & Recycling", { targets: [ "#standard" ] }, [

  test "initializes with configurable watermarks and budget", ->
    client = new AuditClient
      max: tokens: 200000
      session:
        max:
          turns: 10
          tokens: 50000
    assert.equal client.sessionMax.turns, 10
    assert.equal client.sessionMax.tokens, 50000
    assert.equal client.budget, 200000
    assert.equal client.turns, 0
    assert.equal client.tokens, 0

  test "accumulates tokens and turns across multiple evaluations", ->
    client = new AuditClient
      session:
        max:
          turns: 50
          tokens: 50000
      SessionClass: MockSession

    await client.evaluate "prompt 1"
    await client.evaluate "prompt 2"

    assert.equal client.turns, 2
    assert.equal client.tokens, 100

  test "triggers recycle when session reaches turn watermark", ->
    client = new AuditClient
      session:
        max:
          turns: 2
          tokens: 50000
      SessionClass: MockSession

    await client.evaluate "turn 1"
    firstSession = client.session
    assert.equal firstSession.closed, false

    await client.evaluate "turn 2"
    assert.equal firstSession.closed, true
    assert.equal client.session, null

    # Subsequent evaluation creates a new session while retaining cumulative counts
    await client.evaluate "turn 3"
    assert.notEqual client.session, firstSession
    assert.equal client.turns, 3
    assert.equal client.tokens, 150

  test "triggers recycle when session reaches token watermark", ->
    client = new AuditClient
      session:
        max:
          turns: 50
          tokens: 500
      SessionClass: HeavyMockSession

    await client.evaluate "turn 1"
    assert.equal client.session, null
    assert.equal client.tokens, 600

  test "checkRule formats prompt and parses issues cleanly", ->
    client = new AuditClient SessionClass: MockSession
    rule = id: "sample-rule", title: "Sample Rule"
    result = await client.checkRule "x = 1\ny = 2", "src/sample.coffee", rule

    assert.equal result.issues.length, 1
    assert.equal result.issues[ 0 ].line, 2
    assert.equal result.issues[ 0 ].code, "sample-rule"
    assert.equal result.issues[ 0 ].message, "Violation"

]
