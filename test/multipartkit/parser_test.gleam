import gleam/list
import gleam/option.{None, Some}
import gleam/result
import gleeunit/should
import multipartkit

const ct = "multipart/form-data; boundary=BOUNDARY"

const dash = "--BOUNDARY\r\n"

const close = "--BOUNDARY--\r\n"

pub fn parse_single_text_field_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nhello\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.name(field_part) |> should.equal(Some("a"))
  multipartkit.filename(field_part) |> should.equal(None)
  multipartkit.content_type(field_part) |> should.equal(None)
  multipartkit.body(field_part) |> should.equal(<<"hello":utf8>>)
}

pub fn parse_two_fields_preserves_order_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\n1\r\n--BOUNDARY\r\nContent-Disposition: form-data; name=\"b\"\r\n\r\n22\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([first, second]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.name(first) |> should.equal(Some("a"))
  multipartkit.body(first) |> should.equal(<<"1":utf8>>)
  multipartkit.name(second) |> should.equal(Some("b"))
  multipartkit.body(second) |> should.equal(<<"22":utf8>>)
}

pub fn parse_file_part_with_content_type_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"upload\"; filename=\"a.bin\"\r\nContent-Type: application/octet-stream\r\n\r\n":utf8,
    1, 2, 3, "\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([file_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.name(file_part) |> should.equal(Some("upload"))
  multipartkit.filename(file_part) |> should.equal(Some("a.bin"))
  multipartkit.content_type(file_part)
  |> should.equal(Some("application/octet-stream"))
  multipartkit.body(file_part) |> should.equal(<<1, 2, 3>>)
}

pub fn parse_with_preamble_test() {
  let body = <<
    "ignored preamble\r\n--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nx\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(field_part) |> should.equal(<<"x":utf8>>)
}

pub fn parse_with_epilogue_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nx\r\n--BOUNDARY--\r\nepilogue text":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(field_part) |> should.equal(<<"x":utf8>>)
}

pub fn parse_empty_body_part_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"empty\"\r\n\r\n\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(field_part) |> should.equal(<<>>)
  multipartkit.name(field_part) |> should.equal(Some("empty"))
}

pub fn parse_empty_filename_is_a_file_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"upload\"; filename=\"\"\r\n\r\n\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([file_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.name(file_part) |> should.equal(Some("upload"))
  multipartkit.filename(file_part) |> should.equal(Some(""))
  multipartkit.body(file_part) |> should.equal(<<>>)
}

pub fn parse_immediate_close_returns_empty_test() {
  let body = <<close:utf8>>
  multipartkit.parse(body, ct, multipartkit.default_limits)
  |> should.equal(Ok([]))
}

pub fn parse_empty_header_block_with_blank_line_test() {
  // Empty header block, valid because the blank line directly follows the
  // first delimiter terminator.
  let body = <<dash:utf8, "\r\nbody\r\n":utf8, close:utf8>>
  let assert Ok([the_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.headers(the_part) |> should.equal([])
  multipartkit.body(the_part) |> should.equal(<<"body":utf8>>)
}

pub fn parse_preserves_header_order_and_casing_test() {
  let body = <<
    "--BOUNDARY\r\nX-Custom: 1\r\nContent-Disposition: form-data; name=\"a\"\r\nx-custom: 2\r\n\r\nbody\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.headers(field_part)
  |> should.equal([
    #("X-Custom", "1"),
    #("Content-Disposition", "form-data; name=\"a\""),
    #("x-custom", "2"),
  ])
}

pub fn parse_binary_body_is_byte_safe_test() {
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"file\"; filename=\"x\"\r\nContent-Type: application/octet-stream\r\n\r\n":utf8,
    0, 0xFF, 0xFE, 0x80, 0x00, 0x0A, "\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([file_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(file_part)
  |> should.equal(<<0, 0xFF, 0xFE, 0x80, 0x00, 0x0A>>)
}

pub fn parse_part_without_content_disposition_test() {
  // Per spec: parts without Content-Disposition are still surfaced but
  // queries skip them. derive_meta should produce all-None metadata.
  let body = <<
    "--BOUNDARY\r\nX-Custom: 1\r\n\r\npayload\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([the_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.name(the_part) |> should.equal(None)
  multipartkit.filename(the_part) |> should.equal(None)
  multipartkit.body(the_part) |> should.equal(<<"payload":utf8>>)
}

pub fn parse_browser_style_payload_test() {
  // Representative Chrome/Firefox style: multiple fields, file with content-type.
  let ct_value =
    "multipart/form-data; boundary=----WebKitFormBoundary7MA4YWxkTrZu0gW"
  let body = <<
    "------WebKitFormBoundary7MA4YWxkTrZu0gW\r\n":utf8,
    "Content-Disposition: form-data; name=\"username\"\r\n\r\n":utf8,
    "alice\r\n":utf8, "------WebKitFormBoundary7MA4YWxkTrZu0gW\r\n":utf8,
    "Content-Disposition: form-data; name=\"avatar\"; filename=\"face.png\"\r\n":utf8,
    "Content-Type: image/png\r\n\r\n":utf8, 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A,
    0x1A, 0x0A, "\r\n":utf8,
    "------WebKitFormBoundary7MA4YWxkTrZu0gW--\r\n":utf8,
  >>
  let assert Ok([username_part, avatar_part]) =
    multipartkit.parse(body, ct_value, multipartkit.default_limits)
  multipartkit.name(username_part) |> should.equal(Some("username"))
  multipartkit.body(username_part) |> should.equal(<<"alice":utf8>>)
  multipartkit.name(avatar_part) |> should.equal(Some("avatar"))
  multipartkit.filename(avatar_part) |> should.equal(Some("face.png"))
  multipartkit.content_type(avatar_part) |> should.equal(Some("image/png"))
  multipartkit.body(avatar_part)
  |> should.equal(<<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A>>)
}

pub fn parse_boundary_like_text_inside_body_test() {
  // A part body contains a string that LOOKS like a boundary but is missing
  // the line-start anchor.
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nfoo --BOUNDARY in body\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(field_part)
  |> should.equal(<<"foo --BOUNDARY in body":utf8>>)
}

pub fn parse_no_preceding_crlf_for_first_delimiter_test() {
  // Spec: "boundary delimiter line is matched independently of the preceding
  // line ending: the parser accepts CRLF or LF immediately before the leading
  // `--`."  Here the very first delimiter appears at byte 0.
  let body = <<
    "--BOUNDARY\r\nContent-Disposition: form-data; name=\"a\"\r\n\r\nx\r\n--BOUNDARY--\r\n":utf8,
  >>
  let assert Ok([field_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)
  multipartkit.body(field_part) |> should.equal(<<"x":utf8>>)
}

// Browsers follow the HTML standard when they write a form: in a field name
// or file name, `"` becomes `%22`, CR `%0D` and LF `%0A`. The parser returns
// those names as written and keeps the part's headers whole, even when the
// escaped text looks like a header.
pub fn parse_browser_escaped_names_keeps_them_and_the_headers_test() {
  let name = "x%0D%0AX-Injected: 1"
  let filename = "a%22b%0D%0Ac.txt"
  let body = <<
    dash:utf8,
    "Content-Disposition: form-data; name=\"":utf8,
    name:utf8,
    "\"\r\n\r\nvalue\r\n":utf8,
    dash:utf8,
    "Content-Disposition: form-data; name=\"upload%22\"; filename=\"":utf8,
    filename:utf8,
    "\"\r\nContent-Type: text/plain\r\n\r\nfile\r\n":utf8,
    close:utf8,
  >>
  let assert Ok([field_part, file_part]) =
    multipartkit.parse(body, ct, multipartkit.default_limits)

  multipartkit.name(field_part) |> should.equal(Some(name))
  multipartkit.headers(field_part)
  |> should.equal([
    #("Content-Disposition", "form-data; name=\"" <> name <> "\""),
  ])
  multipartkit.header(field_part, "x-injected") |> should.equal(Error(Nil))
  multipartkit.body(field_part) |> should.equal(<<"value":utf8>>)

  multipartkit.name(file_part) |> should.equal(Some("upload%22"))
  multipartkit.filename(file_part) |> should.equal(Some(filename))
  multipartkit.content_type(file_part) |> should.equal(Some("text/plain"))
  multipartkit.body(file_part) |> should.equal(<<"file":utf8>>)
}

pub fn header_value_that_starts_with_a_combining_mark_test() {
  let parse_header = fn(line) {
    multipartkit.parse(
      <<"--b\r\n", line:utf8, "\r\n\r\nx\r\n--b--">>,
      "multipart/mixed; boundary=b",
      multipartkit.default_limits,
    )
    |> result.map(list.map(_, multipartkit.headers))
  }
  assert parse_header("X:\u{301}a") == Ok([[#("X", "\u{301}a")]])
  // The first colon ends the name, also when the mark joins it.
  assert parse_header("X:\u{301}a: b") == Ok([[#("X", "\u{301}a: b")]])
  use line <- list.each([
    ":\u{301}a", "X\u{301}:a", "X Y:\u{301}a", "\u{301}:a", "X\u{301}",
  ])
  assert parse_header(line) == Error(multipartkit.InvalidHeader(line))
}
