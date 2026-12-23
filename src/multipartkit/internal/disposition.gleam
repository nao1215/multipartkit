//// Internal: building and decoding `Content-Disposition` parameter values.

import gleam/bit_array
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import multipartkit/internal/bytes
import multipartkit/internal/text

/// Internal: Build the `Content-Disposition` value for a form-data part.
///
/// The name and filename are quoted strings in UTF-8, as browsers send
/// them. RFC 7578 §4.2 forbids the RFC 5987 `filename*` parameter here. The
/// caller rejects CR, LF and NUL before calling this.
pub fn build_form_data_value(name: String, filename: Option(String)) -> String {
  let base = "form-data; name=" <> quote(name)
  case filename {
    None -> base
    Some(filename) -> base <> "; filename=" <> quote(filename)
  }
}

/// Internal: True when `value` contains CR, LF or NUL, the bytes that would
/// split a header value into more than one line.
pub fn has_header_breaking_bytes(value: String) -> Bool {
  string.contains(value, "\r")
  || string.contains(value, "\n")
  || string.contains(value, "\u{0000}")
}

/// Internal: Decode an RFC 5987 / RFC 8187 `charset'language'value`
/// parameter. Supports UTF-8 and ISO-8859-1. Fails when the value holds a
/// character that is neither an `attr-char` nor `%` with two hex digits, or
/// decodes to CR, LF or NUL.
pub fn decode_extended_value(input: String) -> Result(String, Nil) {
  let input = bit_array.from_string(input)
  use #(charset, input) <- result.try(split_at_quote(input, input, 0))
  use #(_language, input) <- result.try(split_at_quote(input, input, 0))
  use bytes <- result.try(case bytes.is_long_on_javascript(input) {
    True -> percent_decode_blocks(input, [])
    False -> percent_decode(input, <<>>)
  })
  use decoded <- result.try(
    case
      text.equal_bytes_ci(charset, <<"utf-8":utf8>>),
      text.equal_bytes_ci(charset, <<"iso-8859-1":utf8>>)
    {
      True, _ -> bit_array.to_string(bytes)
      False, True -> Ok(latin1_to_utf8(bytes, ""))
      False, False -> Error(Nil)
    },
  )
  // The quoted form cannot carry these bytes either (#50).
  case has_header_breaking_bytes(decoded) {
    True -> Error(Nil)
    False -> Ok(decoded)
  }
}

/// The bytes before and after the first `'` of `start`. `remaining` is what
/// follows its first `size` bytes, which hold none. On Erlang
/// `string.split_once` does not find a quote that a combining mark joins.
fn split_at_quote(
  start: BitArray,
  remaining: BitArray,
  size: Int,
) -> Result(#(BitArray, BitArray), Nil) {
  case remaining {
    <<"'":utf8, rest:bytes>> ->
      Ok(#(bytes.slice_or_empty(start, 0, size), rest))
    <<_, rest:bytes>> -> split_at_quote(start, rest, size + 1)
    _ -> Error(Nil)
  }
}

fn latin1_to_utf8(bytes: BitArray, acc: String) -> String {
  case bytes {
    <<byte, rest:bytes>> ->
      latin1_to_utf8(rest, acc <> code_point_to_string(byte))
    _ -> acc
  }
}

fn code_point_to_string(byte: Int) -> String {
  case string.utf_codepoint(byte) {
    Ok(codepoint) -> string.from_utf_codepoints([codepoint])
    Error(Nil) -> ""
  }
}

/// Decodes 64 bytes or a little less at a time, so that a `%` and its digits
/// are in the same block.
fn percent_decode_blocks(
  input: BitArray,
  pieces: List(BitArray),
) -> Result(BitArray, Nil) {
  let size = case input {
    <<_:bytes-size(62), "%":utf8, _:bytes>> -> 62
    <<_:bytes-size(63), "%":utf8, _:bytes>> -> 63
    _ -> 64
  }
  case input {
    <<block:bytes-size(size), rest:bytes>> ->
      case percent_decode(block, <<>>) {
        Ok(piece) -> percent_decode_blocks(rest, [piece, ..pieces])
        Error(Nil) -> Error(Nil)
      }
    _ ->
      percent_decode(input, <<>>)
      |> result.map(fn(piece) { bytes.join([piece, ..pieces]) })
  }
}

fn percent_decode(remaining: BitArray, acc: BitArray) -> Result(BitArray, Nil) {
  case remaining {
    // A plain `case`, so the recursion is a tail call on JavaScript too.
    <<"%":utf8, high, low, rest:bytes>> ->
      case hex_digit(high), hex_digit(low) {
        Ok(high), Ok(low) ->
          percent_decode(rest, <<acc:bits, { high * 16 + low }>>)
        _, _ -> Error(Nil)
      }
    <<byte, rest:bytes>> ->
      case is_attr_char(byte) {
        True -> percent_decode(rest, <<acc:bits, byte>>)
        False -> Error(Nil)
      }
    _ -> Ok(acc)
  }
}

fn hex_digit(byte: Int) -> Result(Int, Nil) {
  case byte {
    _ if byte >= 0x30 && byte <= 0x39 -> Ok(byte - 0x30)
    _ if byte >= 0x41 && byte <= 0x46 -> Ok(byte - 0x37)
    _ if byte >= 0x61 && byte <= 0x66 -> Ok(byte - 0x57)
    _ -> Error(Nil)
  }
}

/// RFC 5987 §3.2.1 attr-char: ALPHA / DIGIT / "!" / "#" / "$" / "&" / "+" /
/// "-" / "." / "^" / "_" / "`" / "|" / "~".
fn is_attr_char(byte: Int) -> Bool {
  case byte {
    0x21 | 0x23 | 0x24 | 0x26 | 0x2B | 0x2D | 0x2E -> True
    0x5E | 0x5F | 0x60 | 0x7C | 0x7E -> True
    _ -> text.is_alnum(byte)
  }
}

fn quote(value: String) -> String {
  let input = bit_array.from_string(value)
  let escaped = case bytes.is_long_on_javascript(input) {
    True -> bytes.escape_in_blocks(input, escape_quoted(_, <<>>))
    False -> escape_quoted(input, <<>>)
  }
  // Only ASCII bytes were inserted, so the result is still UTF-8.
  "\"" <> result.unwrap(bit_array.to_string(escaped), "") <> "\""
}

fn escape_quoted(remaining: BitArray, acc: BitArray) -> BitArray {
  // Work on bytes: a quote followed by a combining mark is one grapheme, and
  // would not be escaped if this compared graphemes.
  case remaining {
    <<"\\":utf8, rest:bytes>> -> escape_quoted(rest, <<acc:bits, "\\\\":utf8>>)
    <<"\"":utf8, rest:bytes>> -> escape_quoted(rest, <<acc:bits, "\\\"":utf8>>)
    <<byte, rest:bytes>> -> escape_quoted(rest, <<acc:bits, byte>>)
    _ -> acc
  }
}
