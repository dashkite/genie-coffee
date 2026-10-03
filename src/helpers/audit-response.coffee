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
  return true if !message? || typeof message != "string"
  normalized = message.toLowerCase().trim()
  return true if normalized.length == 0
  for pattern in PLACEHOLDER_SUBSTRINGS
    if normalized.includes pattern
      return true
  false

xmlParser = new XMLParser
  ignoreAttributes: false
  attributeNamePrefix: ""
  trimValues: true

extractTaggedBlock = ( text, tagName ) ->
  return null if !text?
  startTag = "<#{ tagName }"
  endTag = "</#{ tagName }>"
  startIndex = text.indexOf startTag
  endIndex = text.indexOf endTag
  if ( startIndex != -1 ) && ( endIndex != -1 ) && ( endIndex > startIndex )
    text.slice startIndex, endIndex + endTag.length
  else
    null

validateLineCoordinate = ( lineAttr, lineCount ) ->
  return undefined if !lineAttr?
  line = parseInt lineAttr, 10
  if isNaN line
    throw new InvalidCoordinateError "Invalid line attribute '#{ lineAttr }' in escalation", { lineAttr }
  if line < 1
    throw new InvalidCoordinateError "Line coordinate must be >= 1, received #{ line }", { line }
  if lineCount? && line > lineCount
    throw new InvalidCoordinateError "Escalation line #{ line } exceeds file length (#{ lineCount } lines)", { line, lineCount }
  line

parseEscalationTag = ( blockXml, lineCount ) ->
  parsed = xmlParser.parse blockXml
  node = parsed.escalation ? parsed.issue
  return null if !node?

  if parsed.issue? && node.severity != "needs-review"
    return null

  line = validateLineCoordinate node.line, lineCount
  rawMessage = node.message ? ( if typeof node == "string" then node else "" )
  message = ( String rawMessage ).trim()

  if isPlaceholderText message
    throw new PlaceholderEchoError "Agent echoed placeholder prompt text in escalation: \"#{ message }\"", { message, line }

  type: "escalation"
  line: line
  message: message

parseEscalation = ( rawText, options = {} ) ->
  escalationBlock = ( extractTaggedBlock rawText, "escalation" ) ?
    ( extractTaggedBlock rawText, "issue" )
  return null if !escalationBlock?
  parseEscalationTag escalationBlock, options.lineCount

parseFixedCode = ( rawText ) ->
  codeBlock = extractTaggedBlock rawText, "fixed_code"
  if codeBlock?
    parsed = xmlParser.parse codeBlock
    rawCode = parsed.fixed_code
    codeStr = if typeof rawCode == "string"
      rawCode
    else if typeof rawCode == "number"
      String rawCode
    else
      ""
    return type: "fixed_code", code: codeStr.trim()

  fenceMatch = rawText?.match /```(?:coffeescript|coffee)?\n([\s\S]*?)```/
  if fenceMatch?
    return type: "fixed_code", code: fenceMatch[ 1 ].trim()

  null

parseAgentResponse = ( rawText, options = {} ) ->
  trimmed = rawText?.trim() ? ""
  if !trimmed
    return type: "empty"

  escalation = parseEscalation trimmed, options
  if escalation?
    return escalation

  fixedCode = parseFixedCode trimmed
  if fixedCode?
    return fixedCode

  throw new ProtocolViolationError "Agent response violated output contract: neither valid code nor valid escalation provided.", { rawText: trimmed }

export {
  parseAgentResponse
  parseEscalation
  parseFixedCode
  isPlaceholderText
  validateLineCoordinate
  ProtocolViolationError
  PlaceholderEchoError
  InvalidCoordinateError
}
