//// Parse and encode multipart bodies a chunk at a time, for bodies too large
//// to hold in memory.
////
//// A part's headers are read whole, but its body is handed out as a
//// `Yielder` of chunks of up to 64 KiB.

import gleam/bit_array
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/yielder.{type Yielder}
import multipartkit.{
  type Limits, type MultipartError, type Part, BodyTooLarge, HeaderTooLarge,
  InvalidBoundary, InvalidContentType, InvalidHeader, MissingBoundary,
  PartTooLarge, TooManyParts, UnexpectedEndOfInput, UnsupportedMediaType,
}
import multipartkit/internal/bytes
import multipartkit/internal/headers as header_block
import multipartkit/internal/scan
import multipartkit/internal/text

/// One part of a streamed multipart body.
///
/// Get one from `parse` or `from_part`. The body can be read only once.
pub opaque type StreamPart {
  // The headers come from a parsed or validated `Part`, so `encode` can write
  // them without checking them again.
  StreamPart(
    headers: List(#(String, String)),
    name: Option(String),
    filename: Option(String),
    content_type: Option(String),
    body: Yielder(Result(BitArray, MultipartError)),
  )
}

/// Returns every header of the part in the order it was written.
///
pub fn headers(part: StreamPart) -> List(#(String, String)) {
  part.headers
}

/// Returns the `name` parameter of a `form-data` part, as
/// `multipartkit.name` does.
///
pub fn name(part: StreamPart) -> Option(String) {
  part.name
}

/// Returns the filename of a `form-data` part, as `multipartkit.filename`
/// does.
///
pub fn filename(part: StreamPart) -> Option(String) {
  part.filename
}

/// Returns the value of the part's `Content-Type` header.
///
pub fn content_type(part: StreamPart) -> Option(String) {
  part.content_type
}

/// Returns the part's body as chunks of up to 64 KiB. An empty body is one
/// empty chunk.
///
/// The yielder can be run once. A read error, such as `PartTooLarge`, comes
/// out as an `Error` item and ends it.
///
pub fn body(part: StreamPart) -> Yielder(Result(BitArray, MultipartError)) {
  part.body
}

/// Parses a multipart body that arrives as chunks.
///
/// The outer `Result` reports a bad `content_type`, with the same errors as
/// `multipartkit.parse`. Each item is a part or the error that stopped
/// parsing, after which the yielder ends.
///
/// Chunks are pulled only when the next part is needed, and the limits are
/// checked as they arrive, so a body or part that is too large fails at the
/// chunk that crosses the limit. Up to one part is held in memory at a time.
/// The results match `multipartkit.parse` however the input is split.
///
/// ## Examples
///
/// ```gleam
/// let assert Ok(parts) =
///   stream.parse(chunks, content_type, multipartkit.default_limits)
/// yielder.each(parts, fn(item) {
///   case item {
///     Ok(part) -> save(stream.name(part), stream.body(part))
///     Error(error) -> log(error)
///   }
/// })
/// ```
///
pub fn parse(
  chunks: Yielder(BitArray),
  content_type: String,
  limits: Limits,
) -> Result(Yielder(Result(StreamPart, MultipartError)), MultipartError) {
  use boundary <- result.map(text.boundary(
    content_type,
    malformed: InvalidContentType,
    not_multipart: UnsupportedMediaType,
    missing: MissingBoundary,
    invalid: InvalidBoundary,
  ))
  let initial =
    State(
      phase: Preamble,
      read: [],
      read_size: 0,
      buffer: <<>>,
      padded: None,
      chunks:,
      bytes_pulled: 0,
      pattern: scan.dash_pattern(boundary),
      limits:,
      parts_count: 0,
      over_limit: limits.max_body_bytes < 0,
    )
  yielder.unfold(initial, step)
}

/// Encodes parts with the given boundary as a yielder of byte chunks.
///
/// An invalid boundary gives a single `Error(InvalidBoundary(boundary))`, as
/// `multipartkit.encode` does. A header or body line that starts with `--`
/// and the boundary is found as it is written, and gives
/// `Error(InvalidBoundary(boundary))` after the chunks before it. An error
/// from a part's body is passed on. Either error ends the yielder.
///
pub fn encode(
  parts: Yielder(StreamPart),
  boundary: String,
) -> Yielder(Result(BitArray, MultipartError)) {
  use <- bool.guard(
    when: !text.is_valid_boundary(boundary),
    return: yielder.single(Error(InvalidBoundary(boundary))),
  )
  let delimiter = <<"--":utf8, boundary:utf8, "\r\n":utf8>>
  let pattern = scan.dash_pattern(boundary)
  let collision = Error(InvalidBoundary(boundary))
  parts
  |> yielder.flat_map(fn(part) {
    let headers = header_block.encode_block(part.headers)
    case scan.check_line_starts(Some(<<>>), headers, pattern) {
      Error(Nil) -> yielder.single(collision)
      Ok(_) ->
        yielder.single(Ok(<<delimiter:bits, headers:bits, "\r\n":utf8>>))
        |> yielder.append(check_body(part.body, pattern, collision))
        |> yielder.append(yielder.single(Ok(<<"\r\n":utf8>>)))
    }
  })
  |> yielder.append(
    yielder.single(Ok(<<"--":utf8, boundary:utf8, "--\r\n":utf8>>)),
  )
  |> stop_after_first_error
}

/// Passes the body chunks on, and replaces the first chunk in which a line
/// starts with the dash-boundary by `collision`.
fn check_body(
  body: Yielder(Result(BitArray, MultipartError)),
  pattern: BitArray,
  collision: Result(BitArray, MultipartError),
) -> Yielder(Result(BitArray, MultipartError)) {
  // The body starts a line, after the blank line that ends the headers.
  yielder.transform(body, Some(<<>>), fn(carry, item) {
    case item {
      Error(error) -> yielder.Next(Error(error), carry)
      Ok(chunk) ->
        case scan.check_line_starts(carry, chunk, pattern) {
          Ok(carry) -> yielder.Next(item, carry)
          Error(Nil) -> yielder.Next(collision, carry)
        }
    }
  })
}

fn stop_after_first_error(
  source: Yielder(Result(BitArray, MultipartError)),
) -> Yielder(Result(BitArray, MultipartError)) {
  yielder.transform(source, False, fn(seen_error, item) {
    use <- bool.guard(when: seen_error, return: yielder.Done)
    yielder.Next(item, result.is_error(item))
  })
}

/// Turns a buffered part into a stream part, for example to pass it to
/// `encode`.
///
pub fn from_part(part: Part) -> StreamPart {
  StreamPart(
    headers: multipartkit.headers(part),
    name: multipartkit.name(part),
    filename: multipartkit.filename(part),
    content_type: multipartkit.content_type(part),
    body: chunk_body(multipartkit.body(part)),
  )
}

/// Reads a body yielder to the end and joins the chunks, stopping at the
/// first error.
///
/// ## Examples
///
/// ```gleam
/// stream.drain_body(stream.body(part))
/// // -> Ok(<<"hello">>)
/// ```
///
pub fn drain_body(
  body: Yielder(Result(BitArray, MultipartError)),
) -> Result(BitArray, MultipartError) {
  yielder.try_fold(body, [], fn(pieces, chunk) {
    result.map(chunk, bytes.push(pieces, _))
  })
  |> result.map(bytes.join)
}

// Parser state ----------------------------------------------------------------

/// Largest body chunk handed out by `body`.
const body_chunk_size: Int = 65_536

type State {
  State(
    phase: Phase,
    // Bytes of this phase that need no second look, for `bytes.join`, and
    // their number. Reading them again at each chunk would take time
    // quadratic in the number of chunks. The preamble is not kept.
    read: List(BitArray),
    read_size: Int,
    // The bytes after them.
    buffer: BitArray,
    // Set while `buffer` starts in the padding of a dash-boundary line: the
    // offset, from the start of the phase, of the line ending before it.
    padded: Option(Int),
    chunks: Yielder(BitArray),
    bytes_pulled: Int,
    pattern: BitArray,
    limits: Limits,
    parts_count: Int,
    // Whether the input pulled so far is over max_body_bytes, which even an
    // empty one is when the limit is negative. The buffer stops at the
    // limit, and needing a byte past it is BodyTooLarge, as in
    // multipartkit.parse.
    over_limit: Bool,
  )
}

/// What the parser is reading.
type Phase {
  /// The bytes before the first delimiter.
  Preamble
  /// The headers of a part.
  Headers
  /// The body of a part, whose headers are in `head`.
  Body(head: Part)
  /// Nothing more: the yielder has finished.
  Finished
}

type Outcome {
  PartReady(part: StreamPart, state: State)
  /// The next phase starts, with bytes that are in the buffer already.
  PhaseDone(state: State)
  NeedMore(state: State)
  NoParts
  Failed(error: MultipartError)
}

// This runs once per phase and once per chunk, and calls only itself, in tail
// position. A call through another function is not turned into a loop on
// JavaScript, and thousands of chunks would overflow the stack.
fn step(
  state: State,
) -> yielder.Step(Result(StreamPart, MultipartError), State) {
  let outcome = case state.phase {
    Preamble -> read_preamble(state)
    Headers -> read_headers(state)
    Body(head) -> read_body(state, head)
    Finished -> NoParts
  }
  case outcome {
    PartReady(part, next) -> yielder.Next(Ok(part), next)
    PhaseDone(next) -> step(next)
    NeedMore(next) ->
      case pull_chunk(next) {
        Ok(next) -> step(next)
        Error(error) -> halt_with(state, error)
      }
    NoParts -> yielder.Done
    Failed(error) -> halt_with(state, error)
  }
}

fn halt_with(
  state: State,
  error: MultipartError,
) -> yielder.Step(Result(StreamPart, MultipartError), State) {
  yielder.Next(Error(error), State(..state, phase: Finished))
}

/// Adds the next chunk to the buffer. Fails with the error for needing a
/// byte past the end of the input or past max_body_bytes.
fn pull_chunk(state: State) -> Result(State, MultipartError) {
  let limit = state.limits.max_body_bytes
  use <- bool.guard(when: state.over_limit, return: Error(BodyTooLarge(limit)))
  case yielder.step(state.chunks) {
    yielder.Done -> Error(UnexpectedEndOfInput)
    yielder.Next(chunk, rest) -> {
      let pulled = state.bytes_pulled + bit_array.byte_size(chunk)
      // Keep only the bytes up to the limit, so that a problem before it is
      // still found, whichever chunk the limit falls in.
      let over_limit = pulled > limit
      let chunk = case over_limit {
        True ->
          bytes.slice_or_empty(chunk, 0, int.max(limit - state.bytes_pulled, 0))
        False -> chunk
      }
      Ok(
        State(
          ..state,
          buffer: bit_array.append(state.buffer, chunk),
          bytes_pulled: pulled,
          chunks: rest,
          over_limit:,
        ),
      )
    }
  }
}

/// Starts a phase after the first `size` bytes of the buffer.
fn start_phase(state: State, phase: Phase, size: Int) -> State {
  State(
    ..state,
    phase:,
    read: [],
    read_size: 0,
    buffer: bytes.skip(state.buffer, size),
    padded: None,
  )
}

/// Moves `size` bytes from the start of the buffer to the ones already read.
fn mark_read(state: State, size: Int) -> State {
  case state.phase, bytes.slice_or_empty(state.buffer, 0, size) {
    _, <<>> -> state
    phase, piece ->
      State(
        ..state,
        read: case phase {
          Preamble -> []
          _ -> bytes.push(state.read, piece)
        },
        read_size: state.read_size + size,
        buffer: bytes.skip(state.buffer, size),
      )
  }
}

/// The bytes of this phase up to offset `end` of the buffer, which is
/// negative when it lies in the ones already read.
fn phase_bytes(state: State, end: Int) -> BitArray {
  case state.read {
    [] -> bytes.slice_or_empty(state.buffer, 0, end)
    read ->
      [bytes.slice_or_empty(state.buffer, 0, int.max(end, 0)), ..read]
      |> bytes.join
      |> bytes.slice_or_empty(0, state.read_size + end)
  }
}

fn read_preamble(state: State) -> Outcome {
  case find_delimiter(state) {
    // A body with no parts. The epilogue still counts against
    // max_body_bytes, as in multipartkit.parse.
    scan.Found(_, scan.Closing) ->
      case drain_epilogue(state) {
        Ok(Nil) -> NoParts
        Error(error) -> Failed(error)
      }
    scan.Found(_, scan.Delimiter(after)) ->
      PhaseDone(start_phase(state, Headers, after))
    scan.Incomplete(_) as unfinished | scan.Padded(..) as unfinished ->
      NeedMore(keep_unfinished(state, unfinished))
  }
}

fn read_headers(state: State) -> Outcome {
  let limit = state.limits.max_header_bytes
  // Only the start of the phase is the start of a line without an LF before
  // it.
  let blank_line = case state.read_size {
    0 -> bytes.find_blank_line(state.buffer, 0)
    _ ->
      bytes.find_newline(state.buffer, 0)
      |> result.try(fn(at) { bytes.find_blank_line(state.buffer, at + 1) })
  }
  case blank_line {
    // Without a blank line yet, fail once the buffered headers are already
    // over the limit instead of pulling the whole body, as
    // multipartkit.parse does for a header block that never ends.
    Error(Nil) -> {
      let size = bit_array.byte_size(state.buffer)
      case state.read_size + size > limit {
        True -> Failed(HeaderTooLarge(limit))
        // A blank line may start with the last LF, or with the last CR.
        False -> NeedMore(mark_read(state, size - 2))
      }
    }
    Ok(#(blank_at, body_start)) -> {
      use <- bool.guard(
        when: state.read_size + body_start > limit,
        return: Failed(HeaderTooLarge(limit)),
      )
      case parse_part_headers(phase_bytes(state, blank_at)) {
        Error(error) -> Failed(error)
        Ok(head) -> PhaseDone(start_phase(state, Body(head), body_start))
      }
    }
  }
}

fn find_delimiter(state: State) -> scan.ScanOutcome {
  let padded =
    option.map(state.padded, fn(line_end) { line_end - state.read_size })
  scan.resume(state.buffer, state.pattern, state.read_size, padded)
}

/// Marks what the next `find_delimiter` need not read again.
fn keep_unfinished(state: State, outcome: scan.ScanOutcome) -> State {
  case outcome {
    scan.Padded(body_until:, last_padding:) ->
      State(
        ..mark_read(state, last_padding),
        padded: Some(state.read_size + body_until),
      )
    scan.Incomplete(body_until) ->
      State(..mark_read(state, body_until), padded: None)
    scan.Found(..) -> state
  }
}

/// Parses one part's header block into a part with an empty body, as
/// `multipartkit.parse` does. `new_part` reads the name, filename and
/// content type, and accepts every header `parse_block` returns.
fn parse_part_headers(block: BitArray) -> Result(Part, MultipartError) {
  use headers <- result.try(header_block.parse_block(block, InvalidHeader))
  multipartkit.new_part(headers:, body: <<>>)
}

fn read_body(state: State, head: Part) -> Outcome {
  let limit = state.limits.max_part_bytes
  case find_delimiter(state) {
    scan.Found(body_end, kind) -> {
      use <- bool.guard(
        when: state.read_size + body_end > limit,
        return: Failed(PartTooLarge(limit)),
      )
      let parts_count = state.parts_count + 1
      use <- bool.guard(
        when: parts_count > state.limits.max_parts,
        return: Failed(TooManyParts(state.limits.max_parts)),
      )
      let part =
        StreamPart(
          ..from_part(head),
          body: chunk_body(phase_bytes(state, body_end)),
        )
      let next = State(..state, parts_count:)
      case kind {
        scan.Delimiter(after) ->
          PartReady(part, start_phase(next, Headers, after))
        // The epilogue after the closing delimiter is ignored, but it still
        // counts against max_body_bytes, as in multipartkit.parse, so the
        // result does not depend on how the input was split.
        scan.Closing ->
          case drain_epilogue(next) {
            Error(error) -> Failed(error)
            Ok(Nil) -> PartReady(part, start_phase(next, Finished, 0))
          }
      }
    }
    // The bytes before body_until are body whatever comes next, so fail
    // as soon as they are over the limit, without pulling more chunks.
    scan.Incomplete(body_until) as unfinished
    | scan.Padded(body_until:, ..) as unfinished ->
      case state.read_size + body_until > limit {
        True -> Failed(PartTooLarge(limit))
        False -> NeedMore(keep_unfinished(state, unfinished))
      }
  }
}

fn drain_epilogue(state: State) -> Result(Nil, MultipartError) {
  let limit = state.limits.max_body_bytes
  use <- bool.guard(when: state.over_limit, return: Error(BodyTooLarge(limit)))
  drain_loop(state.chunks, state.bytes_pulled, limit)
}

fn drain_loop(
  chunks: Yielder(BitArray),
  pulled: Int,
  limit: Int,
) -> Result(Nil, MultipartError) {
  case yielder.step(chunks) {
    yielder.Done -> Ok(Nil)
    yielder.Next(chunk, rest) -> {
      let pulled = pulled + bit_array.byte_size(chunk)
      case pulled > limit {
        True -> Error(BodyTooLarge(limit))
        False -> drain_loop(rest, pulled, limit)
      }
    }
  }
}

fn chunk_body(body: BitArray) -> Yielder(Result(BitArray, MultipartError)) {
  let total = bit_array.byte_size(body)
  use <- bool.guard(when: total == 0, return: yielder.single(Ok(<<>>)))
  yielder.unfold(0, fn(offset) {
    case offset >= total {
      True -> yielder.Done
      False -> {
        let take = int.min(body_chunk_size, total - offset)
        yielder.Next(
          Ok(bytes.slice_or_empty(body, offset, take)),
          offset + take,
        )
      }
    }
  })
}
