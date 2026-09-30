import defaults from "./defaults"

expand = ( targets ) ->
  result = {}
  for target in targets
    result[ target ] = defaults.targets[ target ]
  result

Options = 

  get: ( Genie ) ->
    coffeeConfig = ( Genie.get "coffee" ) ? {}
    options = { defaults..., coffeeConfig... }
    if Array.isArray options.targets
      options.targets = expand options.targets
    auditConfig = coffeeConfig.audit ? {}
    options.audit =
      max: {
        defaults.audit.max...
        ( auditConfig.max ? {} )...
      }
      session:
        max: {
          defaults.audit.session.max...
          ( auditConfig.session?.max ? {} )...
        }
    options

export default Options