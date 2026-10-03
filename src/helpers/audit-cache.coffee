import fs from "node:fs/promises"
import path from "node:path"
import crypto from "node:crypto"

computeContentHash = ( content ) ->
  hash = crypto.createHash "sha1"
  hash.update content
  hash.digest "hex"

resolveDefaultCachePath = ->
  path.join process.cwd(), ".genie", "coffee", "audit", "cache.json"

buildCacheKey = ( hash, ruleId ) ->
  "#{ hash }:#{ ruleId }"

readCacheFile = ( cachePath ) ->
  try
    raw = await fs.readFile cachePath, "utf8"
    JSON.parse raw
  catch error
    if error.code != "ENOENT"
      throw error
    {}

populateEntries = ( entries, records ) ->
  for key, value of records
    entries.set key, value
  return

class AuditCache

  constructor: ( options = {} ) ->
    @cachePath = options.cachePath ? resolveDefaultCachePath()
    @entries = new Map()
    @loaded = false
    @loading = null

  load: ->
    if @loaded
      return @entries
    if @loading?
      return @loading
    @loading = @_performLoad()
    await @loading
    @entries

  _performLoad: ->
    records = await readCacheFile @cachePath
    populateEntries @entries, records
    @loaded = true
    @loading = null
    return

  save: ->
    directory = path.dirname @cachePath
    await fs.mkdir directory, recursive: true
    data = Object.fromEntries @entries.entries()
    await fs.writeFile @cachePath, ( JSON.stringify data, null, 2 ), "utf8"
    return

  has: ( hash, ruleId ) ->
    key = buildCacheKey hash, ruleId
    @entries.has key

  get: ( hash, ruleId ) ->
    key = buildCacheKey hash, ruleId
    @entries.get key

  set: ( hash, ruleId, issues ) ->
    key = buildCacheKey hash, ruleId
    @entries.set key, issues
    await @save()
    return

  clear: ->
    @entries.clear()
    @loaded = false
    @loading = null

export {
  AuditCache
  computeContentHash
  buildCacheKey
}
export default AuditCache
