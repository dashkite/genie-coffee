import defaults from "./defaults"

expand = ( targets ) ->
  result = {}
  for target in targets
    result[ target ] = defaults.targets[ target ]
  result

Options = 

  get: ( Genie ) ->
    coffeeConfig = ( Genie.get "coffee" ) ? {}
    auditTopLevel = ( Genie.get "audit" ) ? {}
    options = { defaults..., coffeeConfig... }
    if Array.isArray options.targets
      options.targets = expand options.targets
    options.audit = {
      defaults.audit...
      auditTopLevel...
      ( coffeeConfig.audit ? {} )...
    }
    options

export default Options