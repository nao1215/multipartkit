//// Inputs that make a parser loop run tens of thousands of times. A
//// recursive call that is not a tail call on JavaScript overflows the stack
//// there with a RangeError, and Erlang gives the same result either way.

import gleam/bit_array
import gleam/float
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleam/string
import gleam/yielder
import multipartkit.{InvalidHeader, InvalidHeaderName}
import multipartkit/stream

const ct = "multipart/form-data; boundary=b"

/// Headers and body of every item, stopping the comparison at an error.
fn parse_chunks(
  chunks: List(BitArray),
  limits: multipartkit.Limits,
) -> List(
  Result(#(List(#(String, String)), BitArray), multipartkit.MultipartError),
) {
  let assert Ok(items) = stream.parse(yielder.from_list(chunks), ct, limits)
  use item <- list.map(yielder.to_list(items))
  case item {
    Ok(part) -> {
      let assert Ok(body) = stream.drain_body(stream.body(part))
      Ok(#(stream.headers(part), body))
    }
    Error(error) -> Error(error)
  }
}

/// 20,000 chunks holding `text` once every 200 chunks. The others are empty,
/// which costs a loop step each and keeps the buffer that every step scans
/// small.
fn many_chunks(text: BitArray) -> List(BitArray) {
  list.repeat([text, ..list.repeat(<<>>, 199)], 100) |> list.flatten
}

// Header names ----------------------------------------------------------------

pub fn header_name_just_under_the_default_limit_is_parsed_test() {
  let name = string.repeat("x", 16_000)
  let body = <<"--b\r\n", name:utf8, ": 1\r\n\r\nhi\r\n--b--\r\n">>
  let assert Ok([part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  assert multipartkit.headers(part) == [#(name, "1")]
  assert multipartkit.body(part) == <<"hi">>
  assert parse_chunks([body], multipartkit.default_limits)
    == [Ok(#([#(name, "1")], <<"hi">>))]
}

pub fn long_header_name_that_ends_badly_is_an_invalid_header_test() {
  let line = string.repeat("x", 16_000) <> " : 1"
  let body = <<"--b\r\n", line:utf8, "\r\n\r\nhi\r\n--b--\r\n">>
  assert multipartkit.parse(body, ct, multipartkit.default_limits)
    == Error(InvalidHeader(line))
  assert parse_chunks([body], multipartkit.default_limits)
    == [Error(InvalidHeader(line))]
}

pub fn new_part_checks_a_long_header_name_to_the_end_test() {
  let name = string.repeat("x", 100_000)
  let assert Ok(part) = multipartkit.new_part([#(name, "1")], <<>>)
  assert multipartkit.headers(part) == [#(name, "1")]
  assert multipartkit.new_part([#(name <> ":", "1")], <<>>)
    == Error(InvalidHeaderName(name <> ":"))
}

// Field and file names --------------------------------------------------------

@external(erlang, "erlang", "monotonic_time")
fn monotonic_time(_unit: Unit) -> Int {
  float.round(uptime() *. 1000.0)
}

type Unit {
  Millisecond
}

@external(javascript, "node:process", "uptime")
fn uptime() -> Float {
  0.0
}

/// Copying what was escaped so far at each character takes longer than this
/// for the names below.
fn assert_takes_less_than_five_seconds(run: fn() -> Nil) -> Nil {
  let start = monotonic_time(Millisecond)
  run()
  assert monotonic_time(Millisecond) - start < 5000
}

pub fn escape_name_of_a_long_name_takes_linear_time_test() {
  use <- assert_takes_less_than_five_seconds
  let name = string.repeat("x", 300_000)
  // Compared in a Bool, so a failure does not print the names.
  assert { multipartkit.escape_name(name) == name }
  let name = string.repeat("a\"b\r\n", 60_000)
  let escaped = string.repeat("a%22b%0D%0A", 60_000)
  assert { multipartkit.escape_name(name) == escaped }
}

pub fn new_field_with_a_long_name_takes_linear_time_test() {
  use <- assert_takes_less_than_five_seconds
  use name <- list.each([
    string.repeat("x", 300_000),
    string.repeat("a\\b\"", 75_000),
    // `string.trim` reads the rest of the spaces at each space on JavaScript.
    "a" <> string.repeat(" ", 300_000) <> "b",
  ])
  let assert Ok(field) = multipartkit.new_field(name:, value: "")
  assert { multipartkit.name(field) == Some(name) }
}

pub fn new_file_with_a_long_filename_takes_linear_time_test() {
  use <- assert_takes_less_than_five_seconds
  let filename = string.repeat("a\\b\"", 100_000)
  let assert Ok(file) =
    multipartkit.new_file(
      name: "f",
      filename:,
      content_type: "text/plain",
      body: <<>>,
    )
  assert { multipartkit.filename(file) == Some(filename) }
}

pub fn long_extended_filename_is_decoded_in_linear_time_test() {
  use <- assert_takes_less_than_five_seconds
  use #(encoded, decoded) <- list.each([
    #("UTF-8''" <> string.repeat("x", 500_000), string.repeat("x", 500_000)),
    #(
      "UTF-8''" <> string.repeat("%e2%82%aca", 100_000),
      string.repeat("€a", 100_000),
    ),
    #(
      "ISO-8859-1''" <> string.repeat("%e9ab", 100_000),
      string.repeat("éab", 100_000),
    ),
  ])
  let value = "form-data; filename*=" <> encoded
  let assert Ok(parsed) = multipartkit.parse_content_disposition(value)
  assert { parsed.filename == Some(decoded) }
}

pub fn content_type_with_a_long_run_of_spaces_takes_linear_time_test() {
  use <- assert_takes_less_than_five_seconds
  let spaces = string.repeat(" ", 200_000)
  let assert Ok(png) =
    multipartkit.new_part([#("Content-Type", "image/png")], <<>>)
  use #(value, is_png) <- list.each([
    #("image/png" <> spaces <> "x", False),
    #("image/png" <> spaces <> "x ;a=b", False),
    #("image/png" <> spaces <> "\t;a=b", True),
    #(spaces <> "image/png\t" <> spaces <> ";a=b", True),
  ])
  let assert Ok(part) = multipartkit.new_part([#("Content-Type", value)], <<>>)
  assert {
    result.is_ok(multipartkit.allowed_content_types(part, ["image/png"]))
    == is_png
  }
  assert {
    result.is_ok(multipartkit.allowed_content_types(png, [value])) == is_png
  }
}

// Chunks ----------------------------------------------------------------------

pub fn stream_part_body_in_many_chunks_test() {
  let chunks =
    list.flatten([
      [<<"--b\r\nX: 1\r\n\r\n">>],
      many_chunks(<<"x">>),
      [<<"\r\n--b--\r\n">>],
    ])
  assert parse_chunks(chunks, multipartkit.default_limits)
    == [Ok(#([#("X", "1")], <<string.repeat("x", 100):utf8>>))]
}

pub fn stream_part_headers_in_many_chunks_test() {
  let chunks =
    list.flatten([
      [<<"--b\r\nX: ">>],
      many_chunks(<<"x">>),
      [<<"\r\n\r\nhi\r\n--b--\r\n">>],
    ])
  assert parse_chunks(chunks, multipartkit.default_limits)
    == [Ok(#([#("X", string.repeat("x", 100))], <<"hi">>))]
}

pub fn stream_preamble_in_many_chunks_test() {
  let chunks =
    list.append(many_chunks(<<"x">>), [<<"\r\n--b\r\n\r\nhi\r\n--b--\r\n">>])
  assert parse_chunks(chunks, multipartkit.default_limits)
    == [Ok(#([], <<"hi">>))]
}

pub fn stream_that_never_ends_a_part_in_many_chunks_test() {
  let chunks = [<<"--b\r\n\r\n">>, ..many_chunks(<<"x">>)]
  assert parse_chunks(chunks, multipartkit.default_limits)
    == [Error(multipartkit.UnexpectedEndOfInput)]
  let limits =
    multipartkit.Limits(..multipartkit.default_limits, max_body_bytes: 106)
  assert parse_chunks(chunks, limits) == [Error(multipartkit.BodyTooLarge(106))]
}

/// 400,000 chunks of one byte in each place where the parser waits for more
/// input. Reading everything again at each chunk takes minutes.
pub fn stream_one_byte_chunks_take_linear_time_test() {
  let bytes = list.repeat(<<"x">>, 400_000)
  let text = string.repeat("x", 400_000)
  let limits =
    multipartkit.Limits(
      ..multipartkit.default_limits,
      max_header_bytes: 500_000,
    )
  let parse = fn(before, chunks, after) {
    parse_chunks(list.flatten([[before], chunks, [after]]), limits)
  }
  // Compared with `==` in a Bool, so a failure does not print the bodies.
  assert {
    parse(<<"--b\r\n\r\n">>, bytes, <<"\r\n--b--">>)
    == [Ok(#([], <<text:utf8>>))]
  }
  assert {
    parse(<<"--b\r\nX: ">>, bytes, <<"\r\n\r\nhi\r\n--b--">>)
    == [Ok(#([#("X", text)], <<"hi">>))]
  }
  assert parse(<<>>, bytes, <<"\r\n--b\r\n\r\nhi\r\n--b--">>)
    == [Ok(#([], <<"hi">>))]
}

pub fn stream_one_byte_chunks_of_padding_take_linear_time_test() {
  let padding = list.repeat(<<" ">>, 100_000)
  let parse = fn(after) {
    parse_chunks(
      list.flatten([[<<"--b\r\n\r\nx\r\n--b">>], padding, [after]]),
      multipartkit.default_limits,
    )
  }
  assert parse(<<"\r\n\r\nhi\r\n--b--">>)
    == [Ok(#([], <<"x">>)), Ok(#([], <<"hi">>))]
  // The padding is body when the line goes on.
  let body = <<"x\r\n--b", string.repeat(" ", 100_000):utf8, "y">>
  assert { parse(<<"y\r\n--b--">>) == [Ok(#([], body))] }
}

pub fn drain_body_of_many_chunks_takes_linear_time_test() {
  let chunk = <<string.repeat("x", 63):utf8, "y">>
  let body = yielder.from_list(list.repeat(Ok(chunk), 100_000))
  // Compared in a Bool, so a failure does not print the body.
  assert {
    stream.drain_body(body) == Ok(bit_array.concat(list.repeat(chunk, 100_000)))
  }
}

// Parts -----------------------------------------------------------------------

pub fn parse_many_parts_with_a_raised_max_parts_test() {
  let body = <<string.repeat("--b\r\n\r\nx\r\n", 50_000):utf8, "--b--\r\n">>
  let limits =
    multipartkit.Limits(..multipartkit.default_limits, max_parts: 50_000)
  // Only counts are compared, so a failure does not print 50,000 parts.
  let count_x = fn(parts) {
    list.count(parts, fn(part) { multipartkit.body(part) == <<"x">> })
  }
  assert multipartkit.parse(body, ct, limits) |> result.map(count_x)
    == Ok(50_000)
  let limits =
    multipartkit.Limits(..multipartkit.default_limits, max_parts: 49_999)
  assert multipartkit.parse(body, ct, limits) |> result.map(count_x)
    == Error(multipartkit.TooManyParts(49_999))
}

// Parameters ------------------------------------------------------------------

pub fn content_disposition_with_many_parameters_test() {
  let parameters =
    list.repeat(Nil, 20_000)
    |> list.index_map(fn(_, index) { #("p" <> int.to_string(index), "1") })
  let value =
    list.map(parameters, fn(parameter) {
      "; " <> parameter.0 <> "=" <> parameter.1
    })
    |> string.concat
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("attachment" <> value)
  assert parsed.parameters == parameters
  assert parsed.name == None
}

pub fn content_disposition_with_a_long_quoted_name_test() {
  let name = string.repeat("x", 100_000)
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("form-data; name=\"" <> name <> "\"")
  assert parsed.name == Some(name)
}

// Combining marks -------------------------------------------------------------

pub fn separator_with_a_combining_mark_is_invalid_test() {
  use value <- list.each([
    "form-data;\u{301}", "form-data; name=\u{301}a", "form-data;\u{301}; name=a",
    "form-data; name=\"a\";;\u{301}",
  ])
  assert multipartkit.parse_content_disposition(value)
    == Error(multipartkit.InvalidContentDisposition(value))
}

pub fn space_with_a_combining_mark_is_not_trimmed_test() {
  let assert Ok(part) = multipartkit.new_part([#("X", " \t \u{301}a \t")], <<>>)
  assert multipartkit.headers(part) == [#("X", " \u{301}a")]
}
