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

Options =

  get: ( Genie ) ->
    _options = ( Genie.get "coffee" ) ? {}
    options = merge defaults, _options
    console.log { options }
    if Array.isArray options.targets
      options.targets = expand options.targets
    options

export default Options
