import gleam/bit_array
import gleam/list
import gleam/option.{Some}
import gleam/result
import gleam/yielder
import gleeunit/should
import multipartkit.{
  BodyTooLarge, HeaderTooLarge, PartTooLarge, TooManyParts, UnexpectedEndOfInput,
}
import multipartkit/stream

const ct = "multipart/form-data; boundary=B"

fn one_part_body() -> BitArray {
  <<
    "--B\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nhello\r\n--B--\r\n":utf8,
  >>
}

pub fn body_too_large_test() {
  let body = one_part_body()
  let limits =
    multipartkit.Limits(
      max_body_bytes: 5,
      max_part_bytes: 1000,
      max_parts: 100,
      max_header_bytes: 1000,
    )
  multipartkit.parse(body, ct, limits)
  |> should.equal(Error(BodyTooLarge(5)))
}

pub fn body_at_limit_succeeds_test() {
  let body = one_part_body()
  let exact = bit_array.byte_size(body)
  let limits =
    multipartkit.Limits(
      max_body_bytes: exact,
      max_part_bytes: 1000,
      max_parts: 100,
      max_header_bytes: 1000,
    )
  case multipartkit.parse(body, ct, limits) {
    Ok(_) -> Nil
    _ -> should.fail()
  }
}

pub fn part_too_large_test() {
  let body = one_part_body()
  let limits =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 4,
      max_parts: 100,
      max_header_bytes: 1000,
    )
  // body "hello" is 5 bytes; limit 4 → exceeds.
  multipartkit.parse(body, ct, limits)
  |> should.equal(Error(PartTooLarge(4)))
}

pub fn part_at_limit_succeeds_test() {
  let body = one_part_body()
  let limits =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 5,
      max_parts: 100,
      max_header_bytes: 1000,
    )
  case multipartkit.parse(body, ct, limits) {
    Ok(_) -> Nil
    _ -> should.fail()
  }
}

pub fn too_many_parts_test() {
  let body = <<
    "--B\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\n1\r\n--B\r\nContent-Disposition: form-data; name=\"b\"\r\n\r\n2\r\n--B--\r\n":utf8,
  >>
  let limits =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 1000,
      max_parts: 1,
      max_header_bytes: 1000,
    )
  multipartkit.parse(body, ct, limits)
  |> should.equal(Error(TooManyParts(1)))
}

pub fn header_too_large_test() {
  let body = <<
    "--B\r\nContent-Disposition: form-data; name=\"a\"\r\nX-Custom: very-long-header-value-here\r\n\r\nx\r\n--B--\r\n":utf8,
  >>
  let limits =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 1000,
      max_parts: 100,
      max_header_bytes: 10,
    )
  multipartkit.parse(body, ct, limits)
  |> should.equal(Error(HeaderTooLarge(10)))
}

pub fn limit_includes_blank_line_terminator_test() {
  // Header line "Content-Disposition: form-data; name=\"a\"\r\n" is 42 bytes;
  // blank-line terminator "\r\n" adds 2 bytes; so body_start - cursor = 44.
  let body = <<
    "--B\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nx\r\n--B--\r\n":utf8,
  >>
  let limits =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 1000,
      max_parts: 100,
      max_header_bytes: 44,
    )
  case multipartkit.parse(body, ct, limits) {
    Ok(_) -> Nil
    _ -> should.fail()
  }
  let strict =
    multipartkit.Limits(
      max_body_bytes: 1000,
      max_part_bytes: 1000,
      max_parts: 100,
      max_header_bytes: 43,
    )
  multipartkit.parse(body, ct, strict)
  |> should.equal(Error(HeaderTooLarge(43)))
  // stream.parse draws the same line.
  assert stream_names(body, limits) == [Ok(Some("a"))]
  assert stream_names(body, strict) == [Error(HeaderTooLarge(43))]
}

fn stream_names(body: BitArray, limits: multipartkit.Limits) {
  let assert Ok(parts) = stream.parse(yielder.single(body), ct, limits)
  parts
  |> yielder.to_list
  |> list.map(result.map(_, stream.name))
}

pub fn zero_limit_rejects_any_part_test() {
  // Limits are plain numbers, so 0 is allowed and means "none".
  let assert Ok(field) = multipartkit.new_field(name: "a", value: "1")
  let #(content_type, body) = multipartkit.encode_form([field])
  let limits = multipartkit.Limits(..multipartkit.default_limits, max_parts: 0)
  multipartkit.parse(body, content_type, limits)
  |> should.equal(Error(multipartkit.TooManyParts(0)))
}

fn stream_items(
  chunks: List(BitArray),
  limits: multipartkit.Limits,
) -> List(Result(BitArray, multipartkit.MultipartError)) {
  let assert Ok(items) = stream.parse(yielder.from_list(chunks), ct, limits)
  yielder.to_list(items)
  |> list.map(result.try(_, fn(part) { stream.drain_body(stream.body(part)) }))
}

pub fn parts_at_limit_succeed_and_one_more_fails_test() {
  let body = <<"--B\r\n\r\na\r\n--B\r\n\r\nb\r\n--B--":utf8>>
  let limits = fn(max_parts) {
    multipartkit.Limits(..multipartkit.default_limits, max_parts:)
  }
  let assert Ok(parts) = multipartkit.parse(body, ct, limits(2))
  assert list.map(parts, multipartkit.body) == [<<"a":utf8>>, <<"b":utf8>>]
  assert multipartkit.parse(body, ct, limits(1)) == Error(TooManyParts(1))

  assert stream_items([body], limits(2)) == [Ok(<<"a":utf8>>), Ok(<<"b":utf8>>)]
  assert stream_items([body], limits(1))
    == [Ok(<<"a":utf8>>), Error(TooManyParts(1))]
}

pub fn stream_reads_a_later_chunk_up_to_the_body_limit_test() {
  // The bad header ends before the limit and the second chunk after it, so
  // the header is the first problem.
  let limits =
    multipartkit.Limits(..multipartkit.default_limits, max_body_bytes: 14)
  assert stream_items(
      [<<"--B\r\n":utf8>>, <<"bad\r\n\r\nmore than the limit":utf8>>],
      limits,
    )
    == [Error(multipartkit.InvalidHeader("bad"))]
  // Here the bad header ends after the limit, so it is not read.
  assert stream_items(
      [<<"--B\r\n":utf8>>, <<"a: b\r\nbad\r\n\r\nmore than the limit":utf8>>],
      limits,
    )
    == [Error(BodyTooLarge(14))]
}

pub fn empty_body_is_over_a_negative_body_limit_test() {
  let limits = fn(max_body_bytes) {
    multipartkit.Limits(..multipartkit.default_limits, max_body_bytes:)
  }
  assert multipartkit.parse(<<>>, ct, limits(-1)) == Error(BodyTooLarge(-1))
  assert stream_items([], limits(-1)) == [Error(BodyTooLarge(-1))]
  assert stream_items([<<>>], limits(-1)) == [Error(BodyTooLarge(-1))]

  assert multipartkit.parse(<<>>, ct, limits(0)) == Error(UnexpectedEndOfInput)
  assert stream_items([], limits(0)) == [Error(UnexpectedEndOfInput)]
}
