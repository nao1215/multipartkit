//// Internal: shared text-grammar primitives used by the Content-Type and
//// Content-Disposition parsers and the boundary check.
////
//// The readers take the UTF-8 bytes of the input. Every character they look
//// for is ASCII, and no byte of a longer character is, so a value is cut out
//// whole. They do not work on graphemes: a combining mark at the start of a
//// quoted value joins the quote before it, and the quote would not be found.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/set.{type Set}
import gleam/string

/// Read either a token or a quoted-string from the head of `input` and
/// return `#(value, rest)`, with the quotes and escapes of a quoted-string
/// removed.
fn read_token_or_quoted(
  input: BitArray,
) -> Result(#(String, BitArray), QuotedFault) {
  case input {
    <<"\"":utf8, rest:bytes>> -> read_quoted_loop(rest, rest, 0, "")
    _ ->
      case read_token(input) {
        #("", _) -> Error(QuotedSyntax)
        token_and_rest -> Ok(token_and_rest)
      }
  }
}

/// `value` is what was read up to the last escape, and the `size` bytes from
/// `start` to `remaining` follow it.
fn read_quoted_loop(
  start: BitArray,
  remaining: BitArray,
  size: Int,
  value: String,
) -> Result(#(String, BitArray), QuotedFault) {
  case remaining {
    <<"\"":utf8, rest:bytes>> -> Ok(#(value <> take(start, size), rest))
    <<"\\":utf8, escaped:bytes>> ->
      case escaped {
        <<byte, rest:bytes>> ->
          case is_quotable(byte) {
            True ->
              read_quoted_loop(escaped, rest, 1, value <> take(start, size))
            False -> Error(QuotedPairInvalid)
          }
        _ -> Error(QuotedSyntax)
      }
    <<_, rest:bytes>> -> read_quoted_loop(start, rest, size + 1, value)
    _ -> Error(QuotedSyntax)
  }
}

/// Whether RFC 9110 §5.6.4 allows `\` before `byte` in a quoted-string: a
/// tab, a space, printable ASCII or a byte outside ASCII, so no other control
/// character.
fn is_quotable(byte: Int) -> Bool {
  byte == 0x09 || { byte >= 0x20 && byte != 0x7F }
}

/// Internal: Skip leading optional whitespace (spaces and tabs) per RFC 7230.
pub fn skip_ows(input: BitArray) -> BitArray {
  case input {
    <<" ":utf8, rest:bytes>> | <<"\t":utf8, rest:bytes>> -> skip_ows(rest)
    _ -> input
  }
}

/// Internal: Read a `token` (RFC 7230) from the head of `input` and return
/// `#(token, rest)`. The token is empty if the head does not start with a
/// token char.
pub fn read_token(input: BitArray) -> #(String, BitArray) {
  read_token_loop(input, input, 0)
}

fn read_token_loop(
  start: BitArray,
  remaining: BitArray,
  size: Int,
) -> #(String, BitArray) {
  case remaining {
    <<byte, rest:bytes>> ->
      case is_token_byte(byte) {
        True -> read_token_loop(start, rest, size + 1)
        False -> #(take(start, size), remaining)
      }
    _ -> #(take(start, size), remaining)
  }
}

/// The first `size` bytes of `input`, which end at a character boundary.
fn take(input: BitArray, size: Int) -> String {
  bit_array.slice(input, 0, size)
  |> result.try(bit_array.to_string)
  |> result.unwrap("")
}

fn is_token_byte(byte: Int) -> Bool {
  case byte {
    // ! # $ % & ' * + - . ^ _ ` | ~
    0x21 | 0x23 | 0x24 | 0x25 | 0x26 | 0x27 | 0x2A | 0x2B | 0x2D | 0x2E -> True
    0x5E | 0x5F | 0x60 | 0x7C | 0x7E -> True
    _ -> is_alnum(byte)
  }
}

/// Internal: Whether `byte` is an ASCII letter or digit.
pub fn is_alnum(byte: Int) -> Bool {
  { byte >= 0x61 && byte <= 0x7A }
  || { byte >= 0x41 && byte <= 0x5A }
  || { byte >= 0x30 && byte <= 0x39 }
}

/// Internal: Why `parse_parameters` failed.
///
/// - `QuotedSyntax`: the quoted-string is malformed in a way that is
///   not a quoted-pair grammar violation (e.g. unterminated, missing
///   opening quote, or an empty token where one was expected), or a
///   parameter is malformed or repeated.
/// - `QuotedPairInvalid`: the input was otherwise a well-formed
///   quoted-string but contained a `\X` escape whose `X` falls outside
///   the RFC 7230 §3.2.6 `quoted-pair` grammar
///   (`HTAB / SP / VCHAR / obs-text`).
pub type QuotedFault {
  QuotedSyntax
  QuotedPairInvalid
}

/// Internal: Lowercase ASCII A-Z; preserve all other code points. Used in
/// places where we must avoid Unicode case-folding (e.g., header names per
/// RFC 7230).
pub fn ascii_lowercase(input: String) -> String {
  string.to_graphemes(input)
  |> list.map(fold_grapheme_ascii)
  |> string.concat
}

fn fold_grapheme_ascii(grapheme: String) -> String {
  case grapheme {
    "A" | "B" | "C" | "D" | "E" | "F" | "G" | "H" | "I" | "J" ->
      string.lowercase(grapheme)
    "K" | "L" | "M" | "N" | "O" | "P" | "Q" | "R" | "S" | "T" ->
      string.lowercase(grapheme)
    "U" | "V" | "W" | "X" | "Y" | "Z" -> string.lowercase(grapheme)
    other -> other
  }
}

/// Internal: `string.trim` in linear time. Looking at the end first is also
/// faster on Erlang.
pub fn trim(text: String) -> String {
  let text = trim_start(text)
  case ends_with_whitespace(text) {
    True -> trim_end(text)
    False -> text
  }
}

fn trim_start(text: String) -> String {
  case string.compare(text, "!"), string.compare(text, "\u{0080}") {
    // It starts with a printable ASCII character, the usual case.
    order.Gt, order.Lt -> text
    _, _ -> string.trim_start(text)
  }
}

/// Whether `text` ends with one of the characters that `string.trim` drops.
fn ends_with_whitespace(text: String) -> Bool {
  string.ends_with(text, " ")
  || string.ends_with(text, "\t")
  || string.ends_with(text, "\n")
  || string.ends_with(text, "\u{000B}")
  || string.ends_with(text, "\f")
  || string.ends_with(text, "\r")
  || string.ends_with(text, "\u{0085}")
  || string.ends_with(text, "\u{200E}")
  || string.ends_with(text, "\u{200F}")
  || string.ends_with(text, "\u{2028}")
  || string.ends_with(text, "\u{2029}")
}

/// `string.trim_end` on JavaScript reads the rest of a run of spaces at each
/// space, so this cuts the text at its spaces instead.
@external(erlang, "string", "trim")
fn trim_end(text: String) -> String {
  let text = case string.ends_with(text, " ") {
    True -> drop_spaces(text, " ")
    False -> text
  }
  let text = case string.ends_with(text, "\t") {
    True -> drop_spaces(text, "\t")
    False -> text
  }
  case ends_with_whitespace(text) {
    True -> drop_end_whitespace(text)
    False -> text
  }
}

fn drop_spaces(text: String, space: String) -> String {
  case string.split_once(text, on: space) {
    // The usual case, one space at the end.
    Ok(#(before, "")) -> before
    Ok(#(before, after)) ->
      case string.trim_start(after) {
        "" -> before
        _ -> drop_last_spaces(text, space)
      }
    Error(Nil) -> text
  }
}

fn drop_last_spaces(text: String, space: String) -> String {
  string.split(text, on: space)
  |> list.reverse
  |> list.drop_while(string.is_empty)
  |> list.reverse
  |> string.join(space)
}

fn drop_end_whitespace(text: String) -> String {
  string.to_utf_codepoints(text)
  |> list.reverse
  |> list.drop_while(fn(codepoint) {
    ends_with_whitespace(string.from_utf_codepoints([codepoint]))
  })
  |> list.reverse
  |> string.from_utf_codepoints
}

/// Internal: True when `rest` starts with a character, such as a combining
/// mark, that forms one grapheme with the space or separator before it.
pub fn is_joined(separator: String, rest: String) -> Bool {
  case string.compare(rest, "\u{0300}") {
    // No character before the first combining mark joins another one.
    order.Lt -> False
    order.Eq | order.Gt -> {
      // Finding a grapheme takes time for all of the text on JavaScript.
      let rest = case string.split_once(rest, on: separator) {
        Ok(#(start, _)) -> start
        Error(Nil) -> rest
      }
      string.first(separator <> rest) != Ok(separator)
    }
  }
}

/// Internal: ASCII case-insensitive equality.
pub fn equals_ci(left: String, right: String) -> Bool {
  left == right
  || {
    let left = bit_array.from_string(left)
    let right = bit_array.from_string(right)
    // Changing the case of an ASCII letter does not change the size.
    bit_array.byte_size(left) == bit_array.byte_size(right)
    && equal_bytes_ci(left, right)
  }
}

/// Internal: `equals_ci` for UTF-8 bytes.
pub fn equal_bytes_ci(left: BitArray, right: BitArray) -> Bool {
  case left, right {
    <<x, left:bytes>>, <<y, right:bytes>> ->
      case lowercase_byte(x) == lowercase_byte(y) {
        True -> equal_bytes_ci(left, right)
        False -> False
      }
    <<>>, <<>> -> True
    _, _ -> False
  }
}

fn lowercase_byte(byte: Int) -> Int {
  case byte {
    _ if byte >= 0x41 && byte <= 0x5A -> byte + 32
    _ -> byte
  }
}

/// Internal: Return the value of the first pair whose key equals `key`
/// ASCII case-insensitively.
pub fn find_ci(
  pairs: List(#(String, String)),
  key: String,
) -> Result(String, Nil) {
  case pairs {
    [] -> Error(Nil)
    [#(k, v), ..rest] ->
      case equals_ci(k, key) {
        True -> Ok(v)
        False -> find_ci(rest, key)
      }
  }
}

/// Internal: Read `; key=value` parameters until the end of the input.
///
/// As in RFC 9110 §5.6.6 an empty parameter (`;;`, or `;` at the end) is
/// skipped. Whitespace may surround `=` only when `spaced_equals` is set:
/// RFC 6266 §4.1 allows it in Content-Disposition, and RFC 9110 does not in
/// a media type. A parameter given twice, ignoring case, is `QuotedSyntax`:
/// RFC 6838 §4.3 and RFC 6266 §4.1 make it an error, and two parsers that
/// pick different copies would read different values.
pub fn parse_parameters(
  input: BitArray,
  spaced_equals spaced_equals: Bool,
) -> Result(List(#(String, String)), QuotedFault) {
  parameters_loop(input, spaced_equals, [], set.new())
}

fn parameters_loop(
  input: BitArray,
  spaced_equals: Bool,
  parameters: List(#(String, String)),
  // The lowercased names in `parameters`, to find a repeat in linear time.
  seen: Set(String),
) -> Result(List(#(String, String)), QuotedFault) {
  // No `use` here: the recursive call must stay a tail call, or a value
  // with thousands of parameters overflows the stack on JavaScript.
  case next_parameter(input, spaced_equals) {
    Error(fault) -> Error(fault)
    Ok(None) -> Ok(list.reverse(parameters))
    Ok(Some(#(#(key, _) as parameter, rest))) -> {
      let name = ascii_lowercase(key)
      case set.contains(seen, name) {
        True -> Error(QuotedSyntax)
        False ->
          parameters_loop(
            rest,
            spaced_equals,
            [parameter, ..parameters],
            set.insert(seen, name),
          )
      }
    }
  }
}

/// Reads the next `; key=value`, skipping empty parameters. `None` at the
/// end of the input.
fn next_parameter(
  input: BitArray,
  spaced_equals: Bool,
) -> Result(Option(#(#(String, String), BitArray)), QuotedFault) {
  case skip_ows(input) {
    <<>> -> Ok(None)
    <<";":utf8, rest:bytes>> ->
      case skip_ows(rest) {
        <<>> -> Ok(None)
        <<";":utf8, _:bytes>> as rest -> next_parameter(rest, spaced_equals)
        rest -> parse_parameter(rest, spaced_equals) |> result.map(Some)
      }
    _ -> Error(QuotedSyntax)
  }
}

fn parse_parameter(
  input: BitArray,
  spaced_equals: Bool,
) -> Result(#(#(String, String), BitArray), QuotedFault) {
  let skip = case spaced_equals {
    True -> skip_ows
    False -> fn(input) { input }
  }
  case read_token(input) {
    #("", _) -> Error(QuotedSyntax)
    #(key, rest) ->
      case skip(rest) {
        <<"=":utf8, rest:bytes>> -> {
          use #(value, rest) <- result.try(read_token_or_quoted(skip(rest)))
          Ok(#(#(key, value), rest))
        }
        _ -> Error(QuotedSyntax)
      }
  }
}

/// Internal: Read the boundary from a `multipart/*` Content-Type value.
///
/// The caller passes its own error constructors: `malformed` gets a value
/// that is not a media type with parameters, `not_multipart` the media type,
/// and `invalid` a boundary that `is_valid_boundary` rejects. `missing` is the
/// error for no `boundary` parameter.
pub fn boundary(
  content_type: String,
  malformed malformed: fn(String) -> error,
  not_multipart not_multipart: fn(String) -> error,
  missing missing: error,
  invalid invalid: fn(String) -> error,
) -> Result(String, error) {
  use #(media_type, rest) <- result.try(
    parse_media_type(skip_ows(bit_array.from_string(content_type)))
    |> result.replace_error(malformed(content_type)),
  )
  use <- bool.guard(
    when: !is_multipart(media_type),
    return: Error(not_multipart(media_type)),
  )
  use parameters <- result.try(
    parse_parameters(rest, spaced_equals: False)
    |> result.replace_error(malformed(content_type)),
  )
  case find_ci(parameters, "boundary") {
    Error(Nil) -> Error(missing)
    Ok(value) ->
      case is_valid_boundary(value) {
        True -> Ok(value)
        False -> Error(invalid(value))
      }
  }
}

fn parse_media_type(input: BitArray) -> Result(#(String, BitArray), Nil) {
  case read_token(input) {
    #("", _) -> Error(Nil)
    #(type_, <<"/":utf8, rest:bytes>>) ->
      case read_token(rest) {
        #("", _) -> Error(Nil)
        #(subtype, tail) -> Ok(#(type_ <> "/" <> subtype, tail))
      }
    _ -> Error(Nil)
  }
}

fn is_multipart(media_type: String) -> Bool {
  string.starts_with(ascii_lowercase(media_type), "multipart/")
}

/// Internal: Return `True` when `value` satisfies the RFC 2046 §5.1.1
/// `boundary` grammar: 1 to 70 `bchars`, not ending in a space. The parser
/// and both encoders use this, so they accept the same boundaries.
pub fn is_valid_boundary(value: String) -> Bool {
  let bytes = bit_array.from_string(value)
  let size = bit_array.byte_size(bytes)
  size >= 1 && size <= 70 && !string.ends_with(value, " ") && all_bchars(bytes)
}

fn all_bchars(bytes: BitArray) -> Bool {
  case bytes {
    <<byte, rest:bytes>> ->
      case is_bchar(byte) {
        True -> all_bchars(rest)
        False -> False
      }
    _ -> True
  }
}

fn is_bchar(byte: Int) -> Bool {
  case byte {
    // ' ( ) + , - . / : = ? _ and space
    0x27 | 0x28 | 0x29 | 0x2B | 0x2C | 0x2D | 0x2E | 0x2F -> True
    0x3A | 0x3D | 0x3F | 0x5F | 0x20 -> True
    _ -> is_alnum(byte)
  }
}
