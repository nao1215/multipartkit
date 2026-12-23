//// Internal: BitArray scanning primitives.
////
//// These helpers are not part of the public API and may change in any
//// release. They live here so the full-body and streaming parsers can share
//// the same boundary-scan logic.

import gleam/bit_array
import gleam/int
import gleam/list
import gleam/order
import gleam/result

/// Internal: Search `haystack` for the first occurrence of `needle` starting
/// at byte offset `from`, scanning byte-by-byte. Returns the offset of the
/// first match, or `Error(Nil)` if no match exists.
///
/// This is an O(n*m) naive scan. Boundary tokens are at most 70 bytes
/// (RFC 2046), which keeps it cheap.
pub fn find_index(
  haystack: BitArray,
  needle: BitArray,
  from: Int,
) -> Result(Int, Nil) {
  find_index_loop(haystack, needle, bit_array.byte_size(needle), from)
}

fn find_index_loop(
  haystack: BitArray,
  needle: BitArray,
  needle_size: Int,
  from: Int,
) -> Result(Int, Nil) {
  case bit_array.slice(haystack, from, needle_size) {
    Error(Nil) -> Error(Nil)
    Ok(window) if window == needle -> Ok(from)
    Ok(_) -> find_index_loop(haystack, needle, needle_size, from + 1)
  }
}

/// Internal: The offset of the first LF at or after byte offset `from`.
pub fn find_newline(buffer: BitArray, from: Int) -> Result(Int, Nil) {
  find_newline_loop(skip(buffer, from), from)
}

fn find_newline_loop(remaining: BitArray, at: Int) -> Result(Int, Nil) {
  case remaining {
    <<"\n":utf8, _:bits>> -> Ok(at)
    <<_, rest:bits>> -> find_newline_loop(rest, at + 1)
    _ -> Error(Nil)
  }
}

/// Internal: Slice a sub-range out of `buffer` and return `<<>>` on out-of-range
/// rather than `Result(_, Nil)`. Callers must validate ranges separately if
/// they need to distinguish empty-by-design from empty-by-out-of-range.
pub fn slice_or_empty(buffer: BitArray, at: Int, length: Int) -> BitArray {
  result.unwrap(bit_array.slice(buffer, at, length), <<>>)
}

/// Internal: Return the slice of `buffer` from byte offset `from` to the end.
pub fn drop(buffer: BitArray, from: Int) -> BitArray {
  slice_or_empty(buffer, from, bit_array.byte_size(buffer) - from)
}

/// Internal: Everything after the first `size` bytes of `buffer`, with the
/// bits of a last byte that is not whole.
pub fn skip(buffer: BitArray, size: Int) -> BitArray {
  case buffer {
    <<_:bytes-size(size), rest:bits>> -> rest
    _ -> <<>>
  }
}

/// Internal: True when the last byte of `buffer` is CR.
pub fn ends_with_cr(buffer: BitArray) -> Bool {
  bit_array.slice(buffer, bit_array.byte_size(buffer) - 1, 1) == Ok(<<13>>)
}

/// Internal: True when `buffer` starts with `prefix`.
pub fn starts_with(buffer: BitArray, prefix: BitArray) -> Bool {
  bit_array.slice(buffer, 0, bit_array.byte_size(prefix)) == Ok(prefix)
}

/// Internal: Locate the blank line that terminates a header block inside
/// `buffer` starting at line offset `from`.
///
/// The blank line is recognised at any line start when the line itself is
/// empty (i.e. begins immediately with `\r\n` or `\n`). `from` is treated as
/// a line start.
///
/// Returns `#(blank_line_offset, body_start_offset)` where:
///
/// - `blank_line_offset` is the offset of the first byte of the blank line
///   itself (same as the first byte of its line terminator).
/// - `body_start_offset` is the offset of the first byte after the blank
///   line terminator.
///
/// Returns `Error(Nil)` if the buffer does not contain a complete blank line
/// after `from`.
pub fn find_blank_line(
  buffer: BitArray,
  from: Int,
) -> Result(#(Int, Int), Nil) {
  case bit_array.slice(buffer, from, 2), bit_array.slice(buffer, from, 1) {
    Ok(<<"\r\n":utf8>>), _ -> Ok(#(from, from + 2))
    _, Ok(<<"\n":utf8>>) -> Ok(#(from, from + 1))
    _, _ ->
      case find_newline(buffer, from) {
        Error(Nil) -> Error(Nil)
        Ok(at) -> find_blank_line(buffer, at + 1)
      }
  }
}

/// Internal: Put `piece` after `pieces`, which hold a long run of bytes with
/// the last piece first.
///
/// Pieces of about the same size are joined, so N bytes added one at a time
/// are copied log N times, and no more than log N pieces are kept.
pub fn push(pieces: List(BitArray), piece: BitArray) -> List(BitArray) {
  case pieces {
    [last, ..rest] ->
      case int.compare(bit_array.byte_size(last), bit_array.byte_size(piece)) {
        order.Lt | order.Eq -> push(rest, bit_array.append(last, piece))
        order.Gt -> [piece, ..pieces]
      }
    [] -> [piece]
  }
}

/// Internal: Join pieces that are in reverse order.
pub fn join(pieces: List(BitArray)) -> BitArray {
  case pieces {
    [piece] -> piece
    _ -> bit_array.concat(list.reverse(pieces))
  }
}

const block_size = 4096

/// Internal: True when a loop should not escape `input` into one `BitArray`
/// a byte at a time. On JavaScript each append copies the bytes before it,
/// so a long input goes through `escape_in_blocks`.
pub fn is_longer_than_block(input: BitArray) -> Bool {
  bit_array.byte_size(input) > block_size
}

/// Internal: Escape a long input with `escape`, a block at a time.
///
/// `plain_size` gets the input and 0, and returns the number of bytes before
/// the first one that `escape` changes. They are copied as a whole.
pub fn escape_in_blocks(
  input: BitArray,
  plain_size plain_size: fn(BitArray, Int) -> Int,
  escape escape: fn(BitArray) -> BitArray,
) -> BitArray {
  escape_blocks_loop(input, plain_size, escape, [])
}

fn escape_blocks_loop(
  input: BitArray,
  plain_size: fn(BitArray, Int) -> Int,
  escape: fn(BitArray) -> BitArray,
  pieces: List(BitArray),
) -> BitArray {
  let size = plain_size(input, 0)
  let pieces = [slice_or_empty(input, 0, size), ..pieces]
  case drop(input, size) {
    <<block:bytes-size(block_size), rest:bytes>> ->
      escape_blocks_loop(rest, plain_size, escape, [escape(block), ..pieces])
    block -> join([escape(block), ..pieces])
  }
}
