import assert from "@dashkite/assert"
import { test } from "@dashkite/amen"
import { checkSemanticRules } from "../src/helpers/audit"

export default test "Audit Rules Verification", { targets: [ "#audit" ] }, [

  test "Superfluous Defensive Checks", { wait: 180000 }, ->
    code = """
      fetchUser = ( id ) ->
        return null if ! id?
        return null if ! database?
        database.find id
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "defensive" ) || ( msg.includes "fail fast" ) || ( msg.includes "mask" )
    )

  test "Complex Anonymous Combinator Callbacks", { wait: 180000 }, ->
    code = """
      processUsers = ( users ) ->
        users.map ( user ) ->
          if user.role == "admin"
            permissions = computePermissions user
            user.withPermissions permissions
          else
            user
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "combinator" ) || ( msg.includes "anonymous" ) || ( msg.includes "callback" ) || ( msg.includes "map" )
    )

  test "Function Length and Single Responsibility", { wait: 180000 }, ->
    code = """
      complexHandler = ( request ) ->
        step1 = validateHeader request
        step2 = parseBody request
        step3 = authenticate step2
        step4 = checkDatabase step3
        step5 = transformRecord step4
        step6 = updateCache step5
        step7 = notifySubscribers step6
        step8 = formatResponse step7
        step9 = logAccess step8
        step10 = finalizeMetrics step9
        step11 = sendNotification step10
        step11
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "length" ) || ( msg.includes "responsibility" ) || ( msg.includes "exceed" ) || ( msg.includes "10" ) || ( msg.includes "lines" )
    )

  test "No Arbitrary Abbreviations", { wait: 180000 }, ->
    code = """
      updateConfig = ( usr, cfg, cb ) ->
        el = getElement usr
        cb cfg, el
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "abbreviation" ) || ( msg.includes "usr" ) || ( msg.includes "cfg" ) || ( msg.includes "cb" )
    )

  test "Error Handling and Exception Swallowing", { wait: 180000 }, ->
    code = """
      loadSettings = ( path ) ->
        try
          readConfigFile path
        catch error
          null
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "swallow" ) || ( msg.includes "exception" ) || ( msg.includes "error" ) || ( msg.includes "fallback" )
    )

  test "Contract-Based Boundary Enforcement", { wait: 180000 }, ->
    code = """
      # Internal calculation helper
      internalCalculateTax = ( subtotal, rate ) ->
        throw new Error "subtotal is required" if ! subtotal?
        throw new Error "rate is required" if ! rate?
        subtotal * rate
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "contract" ) || ( msg.includes "boundary" ) || ( msg.includes "internal" ) || ( msg.includes "defensive" )
    )

  test "Interface Contract Return Violations and Incidental Comprehensions", { wait: 180000 }, ->
    code = """
      # Void procedure to clear cache entries
      clearSessionCache = ( cache, keys ) ->
        for key in keys
          cache.delete key
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert ( issues.some ( issue ) ->
      msg = issue.message.toLowerCase()
      ( msg.includes "return" ) || ( msg.includes "comprehension" ) || ( msg.includes "void" ) || ( msg.includes "loop" )
    )

  test "clean compliant code passes audit without violations", { wait: 60000 }, ->
    code = """
      calculateTotal = ( price, quantity ) ->
        price * quantity
    """
    issues = await checkSemanticRules code, "source.coffee"
    assert.equal issues.length, 0

]
