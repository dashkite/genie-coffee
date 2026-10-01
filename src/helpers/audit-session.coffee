import { spawn } from "node:child_process"
import readline from "node:readline"

class AuditSession

  constructor: ( options = {} ) ->
    @options = options
    @agent = options.agent
    @child = null
    @rl = null
    @turns = 0
    @tokens = 0
    @duration = 0
    @pendingTurn = null

  start: ->
    return if @child?

    env = Object.assign {}, process.env,
      GENIE_COFFEE_AUDIT: "true"

    args = [
      "--input-format", "stream-json"
      "--output-format", "stream-json"
    ]
    args.push "--agent", @agent if @agent?

    @child = spawn "agy", args,
      env: env
      stdio: [ "pipe", "pipe", "pipe" ]

    @rl = readline.createInterface input: @child.stdout

    @rl.on "line", ( line ) =>
      trimmed = line.trim()
      return if trimmed.length == 0
      try
        event = JSON.parse trimmed
        @_handleEvent event
      catch error
        null

    @child.stderr.on "data", ( data ) =>
      null

    @child.on "close", ( code ) =>
      if @pendingTurn?
        { reject } = @pendingTurn
        @pendingTurn = null
        reject new Error "agy stream-json exited unexpectedly with code #{ code }"
      @child = null
      @rl = null

  _handleEvent: ( event ) ->
    switch event.event
      when "result"
        if @pendingTurn?
          { resolve, reject } = @pendingTurn
          @pendingTurn = null

          if event.result.status == "ERROR"
            return reject new Error event.result.error ? "Unknown agy error"

          currentTokens = event.result.usage.total_tokens
          deltaTokens = currentTokens - @tokens
          duration = event.result.duration_seconds
          @tokens = currentTokens
          @turns += 1
          @duration += duration

          resolve
            response: event.result.response.trim()
            usage: event.result.usage
            duration: duration
            tokens: deltaTokens

  send: ( prompt, metadata = {} ) ->
    if ! prompt?
      throw new Error "AuditSession.send: no prompt provided"

    if ! @child?
      @start()

    if @pendingTurn?
      throw new Error "AuditSession: turn already in progress"

    payload = JSON.stringify
      event: "user"
      message:
        content: prompt

    new Promise ( resolve, reject ) =>
      @pendingTurn = Object.assign {}, metadata,
        resolve: resolve
        reject: reject
      @child.stdin.write payload + "\n"

  close: ->
    return Promise.resolve() if ! @child?
    childToClose = @child
    rlToClose = @rl
    @child = null
    @rl = null

    new Promise ( resolve ) ->
      childToClose.stdin?.end()
      timeout = setTimeout ( -> childToClose.kill() ), 2000
      childToClose.on "close", ->
        clearTimeout timeout
        resolve()

export {
  AuditSession
}
export default AuditSession
