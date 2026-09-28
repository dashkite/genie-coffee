dictionary = {}

register = ( key, fn ) ->
  dictionary[ key ] = fn
  fn

get = ( key ) ->
  dictionary[ key ]

export { dictionary, register, register as add, get }
export default register
