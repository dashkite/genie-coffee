import { XMLParser, XMLValidator } from "fast-xml-parser"

class ProtocolViolationError extends Error
  constructor: ( message, details = {} ) ->
    super message
    @name = "ProtocolViolationError"
    @details = details

class PlaceholderEchoError extends ProtocolViolationError
  constructor: ( message, details = {} ) ->
    super message, details
    @name = "PlaceholderEchoError"

class InvalidCoordinateError extends ProtocolViolationError
  constructor: ( message, details = {} ) ->
    super message, details
    @name = "InvalidCoordinateError"

PLACEHOLDER_SUBSTRINGS = [
  "explanation of the architectural question"
  "explanation of architectural question"
  "why developer intervention is required"
  "describe the specific architectural"
  "your_explanation"
  "your question here"
  "your explanation here"
  "<your_explanation"
  "<describe specific"
  "detailed description of the architectural"
]

isPlaceholderText = ( message ) ->
  if !message? || typeof message != "string"
    return true
  normalized = message.toLowerCase().trim()
  if normalized.length == 0
    return true
  for pattern in PLACEHOLDER_SUBSTRINGS
    if normalized.includes pattern
      return true
  false

xmlParser = new XMLParser
  ignoreAttributes: false
  attributeNamePrefix: ""
  trimValues: true

getTagIndices = ( text, tagName ) ->
  start = text.indexOf "<#{ tagName }"
  end = text.indexOf "</#{ tagName }>"
  { start, end }

extractTaggedBlock = ( text, tagName ) ->
  { start, end } = getTagIndices text, tagName
  if ( start != -1 ) && ( end != -1 ) && ( end > start )
    text.slice start, end + "</#{ tagName }>".length
  else
    null

parseCoordinate = ( lineAttr ) ->
  line = parseInt lineAttr, 10
  if isNaN line
    throw new InvalidCoordinateError "Invalid line attribute '#{ lineAttr }'
      in escalation", { lineAttr }
  line

assertLineRange = ( line, lineCount ) ->
  if line < 1
    throw new InvalidCoordinateError "Line coordinate must be >= 1,
      received #{ line }", { line }
  if lineCount? && line > lineCount
    throw new InvalidCoordinateError "Escalation line #{ line } exceeds file
      length (#{ lineCount } lines)", { line, lineCount }

validateLineCoordinate = ( lineAttr, lineCount ) ->
  if !lineAttr?
    return undefined
  line = parseCoordinate lineAttr
  assertLineRange line, lineCount
  line

extractMessageText = ( rawMessage, blockXml ) ->
  if typeof rawMessage == "string"
    return rawMessage
  if typeof rawMessage == "number"
    return String rawMessage
  msgMatch = blockXml.match /<message>([\s\S]*?)<\/message>/i
  if msgMatch? then msgMatch[ 1 ] else ""

validateEscalationMessage = ( message, line ) ->
  if isPlaceholderText message
    throw new PlaceholderEchoError "Agent echoed placeholder prompt text
      in escalation: \"#{ message }\"", { message, line }
  message

extractEscalationNode = ( blockXml ) ->
  parsed = xmlParser.parse blockXml
  node = parsed.escalation ? parsed.issue
  if !node?
    return null
  if parsed.issue? && node.severity != "needs-review"
    return null
  node

parseEscalationTag = ( blockXml, lineCount ) ->
  node = extractEscalationNode blockXml
  if !node?
    return null
  line = validateLineCoordinate node.line, lineCount
  message = ( String extractMessageText node.message, blockXml ).trim()
  validateEscalationMessage message, line
  type: "escalation", status: "escalation", line: line, message: message

parseEscalation = ( rawText, options = {} ) ->
  escalationBlock = ( extractTaggedBlock rawText, "escalation" ) ?
    ( extractTaggedBlock rawText, "issue" )
  if !escalationBlock?
    return null
  parseEscalationTag escalationBlock, options.lineCount

normalizeCodeValue = ( raw ) ->
  code = if typeof raw == "string"
    raw
  else if typeof raw == "number"
    String raw
  else
    ""
  code.trim()

parseXmlFixedCode = ( rawText ) ->
  codeBlock = extractTaggedBlock rawText, "fixed_code"
  if !codeBlock?
    return null
  raw = ( xmlParser.parse codeBlock )?.fixed_code
  type: "fixed_code", status: "fixed", code: normalizeCodeValue raw

parseMarkdownFixedCode = ( rawText ) ->
  fenceMatch = rawText?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
  if !fenceMatch?
    return null
  type: "fixed_code", status: "fixed", code: fenceMatch[ 1 ].trim()

parseFixedCode = ( rawText ) ->
  ( parseXmlFixedCode rawText ) ? ( parseMarkdownFixedCode rawText ) ? null

sanitizeJsonText = ( rawText ) ->
  cleaned = rawText.trim()
  fenceMatch = cleaned.match /```(?:json)?\n?([\s\S]*?)```/
  cleaned = fenceMatch[ 1 ].trim() if fenceMatch?
  if !( ( cleaned.startsWith "{" ) && ( cleaned.endsWith "}" ) )
    return null
  cleaned

parseJsonPayload = ( text ) ->
  try
    parsed = JSON.parse text
    if !parsed? || typeof parsed != "object" || Array.isArray parsed
      return null
    if parsed.status? then parsed else null
  catch
    null

handleJsonFixed = ( parsed ) ->
  if parsed.code? && typeof parsed.code == "string"
    type: "fixed_code", status: "fixed", code: parsed.code.trim()
  else
    type: "fixed", status: "fixed"

handleJsonEscalation = ( parsed, lineCount ) ->
  line = validateLineCoordinate parsed.line, lineCount
  message = ( String ( parsed.message ? "" ) ).trim()
  validateEscalationMessage message, line
  type: "escalation", status: "escalation", line: line, message: message

handleJsonFalsePositive = ( parsed, lineCount ) ->
  line = validateLineCoordinate parsed.line, lineCount
  message = ( String ( parsed.message ? "" ) ).trim()
  type: "false-positive", status: "false-positive", line: line, message: message

dispatchJsonStatus = ( parsed, lineCount ) ->
  switch parsed.status
    when "fixed" then handleJsonFixed parsed
    when "escalation" then handleJsonEscalation parsed, lineCount
    when "false-positive" then handleJsonFalsePositive parsed, lineCount
    else null

parseJsonInput = ( rawText ) ->
  cleaned = sanitizeJsonText rawText
  if !cleaned?
    return null
  parseJsonPayload cleaned

parseJsonFixResponse = ( rawText, options = {} ) ->
  parsed = parseJsonInput rawText
  if !parsed?
    return null
  dispatchJsonStatus parsed, options.lineCount

PARSING_STRATEGIES = [
  parseJsonFixResponse
  parseEscalation
  parseFixedCode
]

runParsingPipeline = ( text, options ) ->
  for strategy in PARSING_STRATEGIES
    result = strategy text, options
    if result?
      return result
  null

parseAgentResponse = ( rawText, options = {} ) ->
  trimmed = rawText?.trim() ? ""
  if !trimmed
    return type: "empty"
  result = runParsingPipeline trimmed, options
  if result?
    return result
  throw new ProtocolViolationError "Agent response violated output contract:
    neither valid code nor valid escalation provided.", { rawText: trimmed }

export {
  parseAgentResponse
  parseJsonFixResponse
  parseEscalation
  parseFixedCode
  isPlaceholderText
  validateLineCoordinate
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
}
