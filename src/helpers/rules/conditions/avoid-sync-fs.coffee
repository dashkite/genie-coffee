import register from "./registry"

SYNC_FS_METHODS = new Set [
  "readFileSync"
  "writeFileSync"
  "existsSync"
  "mkdirSync"
  "rmdirSync"
  "rmSync"
  "unlinkSync"
  "statSync"
  "lstatSync"
  "readdirSync"
  "copyFileSync"
  "renameSync"
  "appendFileSync"
  "accessSync"
  "chmodSync"
  "chownSync"
  "realpathSync"
  "symlinkSync"
  "truncateSync"
  "openSync"
  "readSync"
  "writeSync"
  "closeSync"
]

condition = ( context, params ) ->
  filePath = context.source?.path ? context.filePath ? context.path ? ""
  if ( filePath.length > 0 ) && /(?:^|\/)(bin|scripts|tasks)\//.test filePath
    return []

  { input, tokens } = context
  return [] if !tokens? || tokens.length == 0

  matches = []
  rawInput = input ? ""

  for token, index in tokens
    loc = token[ 2 ]
    continue if !loc?

    isSyncCall = false

    if ( token[ 0 ] == "PROPERTY" ) && ( SYNC_FS_METHODS.has token[ 1 ] )
      prev = tokens[ index - 1 ]
      if prev?[ 0 ] == "."
        isSyncCall = true

    else if ( token[ 0 ] == "IDENTIFIER" ) && ( SYNC_FS_METHODS.has token[ 1 ] )
      nextTok = tokens[ index + 1 ]
      prevTok = tokens[ index - 1 ]
      isImport = ( prevTok?[ 0 ] == "{" ) || ( prevTok?[ 0 ] == "IMPORT" )
      if ( nextTok?[ 0 ] == "CALL_START" ) && !isImport
        isSyncCall = true

    if isSyncCall
      start = loc.range?[ 0 ] ? 0
      end = loc.range?[ 1 ] ? start
      matches.push
        line: loc.first_line + 1
        column: loc.first_column + 1
        range: [ start, end ]
        value: rawInput.slice start, end
        token: token

  matches

register "avoid-sync-fs", condition

export default condition
export { SYNC_FS_METHODS }
