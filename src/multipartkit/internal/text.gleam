//// Internal: shared text-grammar primitives used by the Content-Type and
//// Content-Disposition parsers and the boundary check.
////
//// These helpers operate on `String` values (which are UTF-8 in Gleam) but
//// only ever inspect ASCII bytes in this library. Non-ASCII content inside
//// header values is preserved verbatim by quoted-string handling.
////
//// The readers take the input as a list of graphemes, from
//// `string.to_graphemes`. On JavaScript each `string.pop_grapheme` copies the
//// whole rest of the string, so popping one at a time takes time and memory
//// quadratic in the length.

import gleam/bit_array
import gleam/bool
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/set.{type Set}
import gleam/string

/// Internal: Skip leading optional whitespace (spaces and tabs) per RFC 7230.
pub fn skip_ows(input: List(String)) -> List(String) {
  case input {
    [" ", ..rest] | ["\t", ..rest] -> skip_ows(rest)
    _ -> input
  }
}

/// Internal: Read a `token` (RFC 7230) from the head of `input` and return
/// `#(token, rest)`. The token is empty if the head does not start with a
/// token char.
pub fn read_token(input: List(String)) -> #(String, List(String)) {
  read_token_loop(input, "")
}

fn read_token_loop(
  input: List(String),
  acc: String,
) -> #(String, List(String)) {
  case input {
    [grapheme, ..rest] ->
      case is_token_char(grapheme) {
        True -> read_token_loop(rest, acc <> grapheme)
        False -> #(acc, input)
      }
    [] -> #(acc, input)
  }
}

/// Puts back what followed a separator in its grapheme, such as the combining
/// mark in `=` and U+0301, which is part of the value.
fn put_back(mark: String, rest: List(String)) -> List(String) {
  case mark {
    "" -> rest
    _ -> [mark, ..rest]
  }
}

fn is_token_char(grapheme: String) -> Bool {
  case grapheme {
    "!" | "#" | "$" | "%" | "&" | "'" | "*" | "+" | "-" | "." -> True
    "^" | "_" | "`" | "|" | "~" -> True
    other -> is_alnum(other)
  }
}

fn is_alnum(grapheme: String) -> Bool {
  case grapheme {
    "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" -> True
    "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" | "j" -> True
    "k" | "l" | "m" | "n" | "o" | "p" | "q" | "r" | "s" | "t" -> True
    "u" | "v" | "w" | "x" | "y" | "z" -> True
    "A" | "B" | "C" | "D" | "E" | "F" | "G" | "H" | "I" | "J" -> True
    "K" | "L" | "M" | "N" | "O" | "P" | "Q" | "R" | "S" | "T" -> True
    "U" | "V" | "W" | "X" | "Y" | "Z" -> True
    _ -> False
  }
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

/// Read either a token or a quoted-string from the head of `input` and
/// return `#(value, rest)`, with the quotes and escapes of a quoted-string
/// removed.
fn read_token_or_quoted(
  input: List(String),
) -> Result(#(String, List(String)), QuotedFault) {
  case input {
    ["\"", ..rest] -> read_quoted_loop(rest, "")
    _ ->
      case read_token(input) {
        #("", _) -> Error(QuotedSyntax)
        token_and_rest -> Ok(token_and_rest)
      }
  }
}

fn read_quoted_loop(
  input: List(String),
  acc: String,
) -> Result(#(String, List(String)), QuotedFault) {
  case input {
    [] | ["\\"] -> Error(QuotedSyntax)
    ["\"", ..rest] -> Ok(#(acc, rest))
    ["\\", escaped, ..rest] ->
      case is_quotable(escaped) {
        True -> read_quoted_loop(rest, acc <> escaped)
        False -> Error(QuotedPairInvalid)
      }
    [grapheme, ..rest] -> read_quoted_loop(rest, acc <> grapheme)
  }
}

/// Whether RFC 9110 §5.6.4 allows `\` before `grapheme` in a quoted-string:
/// a tab, a space, printable ASCII or anything outside ASCII, so no other
/// control character.
fn is_quotable(grapheme: String) -> Bool {
  case bit_array.from_string(grapheme) {
    <<byte>> -> byte == 0x09 || { byte >= 0x20 && byte != 0x7F }
    _ -> True
  }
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

/// Internal: ASCII case-insensitive equality.
pub fn equals_ci(a: String, b: String) -> Bool {
  ascii_lowercase(a) == ascii_lowercase(b)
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
  input: List(String),
  spaced_equals spaced_equals: Bool,
) -> Result(List(#(String, String)), QuotedFault) {
  parameters_loop(input, spaced_equals, [], set.new())
}

fn parameters_loop(
  input: List(String),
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
  input: List(String),
  spaced_equals: Bool,
) -> Result(Option(#(#(String, String), List(String))), QuotedFault) {
  case skip_ows(input) {
    [] -> Ok(None)
    [";" <> mark, ..rest] ->
      case skip_ows(put_back(mark, rest)) {
        [] -> Ok(None)
        [";" <> _, ..] as rest -> next_parameter(rest, spaced_equals)
        rest -> parse_parameter(rest, spaced_equals) |> result.map(Some)
      }
    _ -> Error(QuotedSyntax)
  }
}

fn parse_parameter(
  input: List(String),
  spaced_equals: Bool,
) -> Result(#(#(String, String), List(String)), QuotedFault) {
  let skip = case spaced_equals {
    True -> skip_ows
    False -> fn(input) { input }
  }
  case read_token(input) {
    #("", _) -> Error(QuotedSyntax)
    #(key, rest) ->
      case skip(rest) {
        ["=" <> mark, ..rest] -> {
          use #(value, rest) <- result.try(
            read_token_or_quoted(skip(put_back(mark, rest))),
          )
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
    parse_media_type(skip_ows(string.to_graphemes(content_type)))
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

fn parse_media_type(
  input: List(String),
) -> Result(#(String, List(String)), Nil) {
  case read_token(input) {
    #("", _) -> Error(Nil)
    #(type_, ["/" <> mark, ..rest]) ->
      case read_token(put_back(mark, rest)) {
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
  let length = string.length(value)
  length >= 1
  && length <= 70
  && !string.ends_with(value, " ")
  && list.all(string.to_graphemes(value), is_bchar)
}

fn is_bchar(grapheme: String) -> Bool {
  case grapheme {
    "'" | "(" | ")" | "+" | "_" | "," | "-" | "." -> True
    "/" | ":" | "=" | "?" | " " -> True
    other -> is_alnum(other)
  }
}
