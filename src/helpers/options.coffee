import defaults from "./defaults"

merge = ( a, b ) ->
  if ( Array.isArray b )
    if ( Array.isArray a )
      [ a..., b... ]
    else
      b
  else if b?
    if a?
      result = {}
      for key, value of a
        result[ key ] = value
      for key, value of b
        if a[ key ]?
          result[ key ] = merge a[ key ], value
        else
          result[ key ] = value
      result
    else b
  else b

expand = ( targets ) ->
  result = {}
  for target in targets
    result[ target ] = defaults.targets[ target ]
  result

zeroes =
  iterations: 0
  tokens: 0
  duration: 0

Options =

  get: ( Genie ) ->
    _options = ( Genie.get "coffee" ) ? {}
    options = merge defaults, _options
    if Array.isArray options.targets
      options.targets = expand options.targets
    # override defaults completely if present
    if _options.audit?.max?
      options.audit.max = { zeroes..., _options.audit.max... }
    options

export default Options
