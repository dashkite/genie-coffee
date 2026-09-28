dictionary = {}

add = ( key, fn ) ->
  dictionary[ key ] = fn
  fn

get = ( key ) ->
  dictionary[ key ]

export { dictionary, add, get }
export default { dictionary, add, get }
