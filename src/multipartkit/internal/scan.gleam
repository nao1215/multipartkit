//// Internal: boundary delimiter scanner shared by the full-body and
//// streaming parsers.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import multipartkit/internal/bytes

/// Internal: kind of delimiter line that was matched.
pub type DelimiterKind {
  /// `--boundary` followed by CRLF or LF. `after` is the offset just past
  /// that line ending.
  Delimiter(after: Int)
  /// `--boundary--`. What follows it is the epilogue, which is ignored.
  Closing
}

/// Internal: result of scanning for the next boundary delimiter starting at
/// byte offset `from`.
pub type ScanOutcome {
  /// `body_end` is the offset of the first byte of the line-ending that
  /// precedes the delimiter, and never less than `from`. The line-ending
  /// belongs to the delimiter (RFC 2046 §5.1.1), so when it is the blank
  /// line that ended the headers, the body is empty.
  Found(body_end: Int, kind: DelimiterKind)
  /// The buffer does not yet contain a complete delimiter; more input is
  /// needed (streaming case) or the input ended unexpectedly (full-body case).
  ///
  /// `body_until` is the offset before which no delimiter can still start,
  /// whatever bytes come next: every byte before it belongs to the body.
  Incomplete(body_until: Int)
  /// The same, but the buffer ends in the padding of a dash-boundary line,
  /// which can be of any length. `body_until` is the line ending before that
  /// line, and `last_padding` the offset of the last space or tab. `resume`
  /// goes on from there.
  Padded(body_until: Int, last_padding: Int)
}

/// Internal: build the `--boundary` byte pattern as a BitArray.
pub fn dash_pattern(boundary: String) -> BitArray {
  bit_array.append(<<"--":utf8>>, bit_array.from_string(boundary))
}

/// Internal: scan `buffer` starting at `from` for the next valid boundary
/// delimiter line.
pub fn find_delimiter(
  buffer: BitArray,
  pattern: BitArray,
  from: Int,
) -> ScanOutcome {
  scan_loop(buffer, pattern, from, from)
}

/// Internal: go on with a scan that returned `Incomplete` or `Padded`, now
/// that `buffer` has more bytes at its end and has lost `dropped` bytes at
/// its start. All offsets, also in the result, count from the start of
/// `buffer`, so one before it is negative.
///
/// After `Incomplete(body_until)` the bytes before `body_until` can be
/// dropped, and `padded` is `None`. After `Padded(body_until, last_padding)`
/// the bytes before `last_padding` can be, and `padded` is `body_until`.
pub fn resume(
  buffer: BitArray,
  pattern: BitArray,
  dropped: Int,
  padded: Option(Int),
) -> ScanOutcome {
  case padded {
    None -> scan_loop(buffer, pattern, -dropped, 0)
    Some(line_end) -> {
      let at = skip_lwsp(buffer, 0)
      case read_line_ending(buffer, at) {
        Complete(kind) -> Found(line_end, kind)
        Unfinished(_) -> Padded(line_end, at - 1)
        NotDelimiter -> scan_loop(buffer, pattern, -dropped, 0)
      }
    }
  }
}

fn scan_loop(
  buffer: BitArray,
  pattern: BitArray,
  start: Int,
  from: Int,
) -> ScanOutcome {
  let pattern_size = bit_array.byte_size(pattern)
  case bytes.find_index(buffer, pattern, from) {
    // A delimiter that is still to come starts at least `pattern - 1` bytes
    // before the end, after a line ending of up to 2 bytes.
    Error(Nil) ->
      Incomplete(int.max(start, bit_array.byte_size(buffer) - pattern_size - 1))
    Ok(at) ->
      case previous_line_end(buffer, start, at) {
        Error(Nil) -> scan_loop(buffer, pattern, start, at + 1)
        Ok(line_end) ->
          case read_line_rest(buffer, at + pattern_size) {
            Complete(kind) -> Found(int.max(line_end, start), kind)
            Unfinished(line_at) if line_at > at + pattern_size ->
              Padded(int.max(line_end, start), line_at - 1)
            Unfinished(_) -> Incomplete(int.max(line_end, start))
            NotDelimiter -> scan_loop(buffer, pattern, start, at + 1)
          }
      }
  }
}

/// The offset of the line ending just before `at`, or `Error(Nil)` when `at`
/// does not start a line. The first byte of the buffer starts one when no
/// bytes before it were dropped, which would make `start` negative.
fn previous_line_end(
  buffer: BitArray,
  start: Int,
  at: Int,
) -> Result(Int, Nil) {
  case
    at,
    bit_array.slice(buffer, at - 2, 2),
    bit_array.slice(buffer, at - 1, 1)
  {
    0, _, _ if start == 0 -> Ok(0)
    _, Ok(<<"\r\n":utf8>>), _ -> Ok(at - 2)
    _, _, Ok(<<"\n":utf8>>) -> Ok(at - 1)
    _, _, _ -> Error(Nil)
  }
}

/// What the bytes after a dash-boundary make of its line.
type LineRest {
  Complete(kind: DelimiterKind)
  NotDelimiter
  /// More bytes are needed from offset `at`, after the padding read so far.
  Unfinished(at: Int)
}

fn read_line_rest(buffer: BitArray, at: Int) -> LineRest {
  // RFC 2046 §5.1.1: close-delimiter := delimiter "--". The `--` comes right
  // after the boundary, and transport-padding := *LWSP-char only after that.
  case bit_array.slice(buffer, at, 2), bit_array.slice(buffer, at, 1) {
    Ok(<<"--":utf8>>), _ -> Complete(Closing)
    Error(Nil), Ok(<<"-":utf8>>) -> Unfinished(at)
    _, _ -> read_line_ending(buffer, skip_lwsp(buffer, at))
  }
}

fn read_line_ending(buffer: BitArray, at: Int) -> LineRest {
  case bit_array.slice(buffer, at, 2), bit_array.slice(buffer, at, 1) {
    Ok(<<"\r\n":utf8>>), _ -> Complete(Delimiter(at + 2))
    _, Ok(<<"\n":utf8>>) -> Complete(Delimiter(at + 1))
    // A CR at the end may still be followed by LF.
    Error(Nil), Ok(<<"\r":utf8>>) | _, Error(Nil) -> Unfinished(at)
    _, _ -> NotDelimiter
  }
}

fn skip_lwsp(buffer: BitArray, at: Int) -> Int {
  case bit_array.slice(buffer, at, 1) {
    Ok(<<" ":utf8>>) | Ok(<<"\t":utf8>>) -> skip_lwsp(buffer, at + 1)
    _ -> at
  }
}

/// Internal: Check `data` for a line that starts with `pattern`, the
/// dash-boundary that RFC 2046 §5.1.1 forbids at the start of any line in
/// a body part. A line starts after LF, and at offset 0 when `carry` is
/// `Some`.
///
/// `carry` is the start of a line left over from the previous call on the
/// same part, so a chunked body is checked as if it were whole. Returns
/// `Error(Nil)` on a match, otherwise the carry for the next chunk: the
/// last line when it is still a prefix of `pattern`.
pub fn check_line_starts(
  carry: Option(BitArray),
  data: BitArray,
  pattern: BitArray,
) -> Result(Option(BitArray), Nil) {
  let #(data, at_line_start) = case carry {
    Some(<<>>) -> #(data, True)
    Some(start) -> #(<<start:bits, data:bits>>, True)
    None -> #(data, False)
  }
  use <- bool.guard(
    when: { at_line_start && bytes.starts_with(data, pattern) }
      || result.is_ok(bytes.find_index(data, <<"\n":utf8, pattern:bits>>, 0)),
    return: Error(Nil),
  )
  let size = bit_array.byte_size(data)
  let pattern_size = bit_array.byte_size(pattern)
  // Only a last line shorter than the pattern can still grow into it.
  let last_line = case last_newline(data, size - 1, size - pattern_size) {
    Ok(at) -> Ok(bytes.drop(data, at + 1))
    Error(Nil) if at_line_start && size < pattern_size -> Ok(data)
    Error(Nil) -> Error(Nil)
  }
  case last_line {
    Ok(line) ->
      case bytes.starts_with(pattern, line) {
        True -> Ok(Some(line))
        False -> Ok(None)
      }
    Error(Nil) -> Ok(None)
  }
}

fn last_newline(data: BitArray, at: Int, lowest: Int) -> Result(Int, Nil) {
  use <- bool.guard(when: at < 0 || at < lowest, return: Error(Nil))
  case bit_array.slice(data, at, 1) {
    Ok(<<10>>) -> Ok(at)
    _ -> last_newline(data, at - 1, lowest)
  }
}
