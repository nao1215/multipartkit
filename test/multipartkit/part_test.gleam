import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import multipartkit.{
  type Part, InvalidContentDisposition, InvalidHeaderName, InvalidHeaderValue,
}

fn sample() -> Part {
  let assert Ok(p) =
    multipartkit.new_part(
      headers: [
        #("Content-Disposition", "form-data; name=\"a\""),
        #("X-Trace", "first"),
        #("x-trace", "second"),
      ],
      body: <<>>,
    )
  p
}

pub fn header_finds_first_match_case_insensitively_test() {
  multipartkit.header(sample(), "X-TRACE") |> should.equal(Ok("first"))
}

pub fn header_returns_error_when_missing_test() {
  multipartkit.header(sample(), "Content-Type") |> should.equal(Error(Nil))
}

pub fn headers_keep_order_and_case_test() {
  multipartkit.headers(sample())
  |> should.equal([
    #("Content-Disposition", "form-data; name=\"a\""),
    #("X-Trace", "first"),
    #("x-trace", "second"),
  ])
}

pub fn header_lookup_uses_ascii_only_case_folding_test() {
  // Unicode lowercasing folds `İ` towards `i`; header names must not.
  let assert Ok(p) =
    multipartkit.new_part(headers: [#("x-custom-i", "value")], body: <<>>)
  multipartkit.header(p, "X-Custom-İ") |> should.equal(Error(Nil))
  multipartkit.header(p, "X-CUSTOM-I") |> should.equal(Ok("value"))
  // A header name is printable ASCII, so `İ` cannot be in one.
  multipartkit.new_part(headers: [#("X-Custom-İ", "value")], body: <<>>)
  |> should.equal(Error(InvalidHeaderName("X-Custom-İ")))
}

pub fn new_part_rejects_header_breaking_values_test() {
  // #28: a value with CR or LF would add header lines on the wire.
  multipartkit.new_part(
    headers: [#("X-Foo", "good\nX-Injected: malicious")],
    body: <<>>,
  )
  |> should.equal(
    Error(InvalidHeaderValue("X-Foo", "good\nX-Injected: malicious")),
  )
  multipartkit.new_part(
    headers: [#("X-Foo", "good\r\nX-Injected: malicious")],
    body: <<>>,
  )
  |> should.equal(
    Error(InvalidHeaderValue("X-Foo", "good\r\nX-Injected: malicious")),
  )
  multipartkit.new_part(
    headers: [#("X-Foo", "good\u{0000}injected")],
    body: <<>>,
  )
  |> should.equal(Error(InvalidHeaderValue("X-Foo", "good\u{0000}injected")))
}

pub fn new_part_rejects_bad_header_names_test() {
  multipartkit.new_part(headers: [#("X-Foo\nX-Injected", "value")], body: <<>>)
  |> should.equal(Error(InvalidHeaderName("X-Foo\nX-Injected")))
  // The parser splits at the first `:`.
  multipartkit.new_part(headers: [#("X-Foo: smuggled", "value")], body: <<>>)
  |> should.equal(Error(InvalidHeaderName("X-Foo: smuggled")))
  // The parser rejects an empty name, so it could not round trip.
  multipartkit.new_part(headers: [#("", "value")], body: <<>>)
  |> should.equal(Error(InvalidHeaderName("")))
}

pub fn new_part_rejects_bad_content_disposition_test() {
  multipartkit.new_part(
    headers: [#("Content-Disposition", "; name=x")],
    body: <<>>,
  )
  |> should.equal(Error(InvalidContentDisposition("; name=x")))
}

pub fn new_part_trims_ows_test() {
  // #29: the parser trims spaces and tabs around values, so new_part does
  // too, and inner whitespace stays.
  let assert Ok(p) =
    multipartkit.new_part(
      headers: [
        #("X-A", " spaced"),
        #("X-B", "spaced "),
        #("X-C", "\t value \t"),
        #("X-D", "  hello world  "),
      ],
      body: <<>>,
    )
  multipartkit.headers(p)
  |> should.equal([
    #("X-A", "spaced"),
    #("X-B", "spaced"),
    #("X-C", "value"),
    #("X-D", "hello world"),
  ])
}

pub fn new_part_reads_fields_from_headers_test() {
  let assert Ok(p) =
    multipartkit.new_part(
      headers: [
        #("content-disposition", "form-data; name=\"up\"; filename=\"a.bin\""),
        #("content-type", "application/octet-stream"),
      ],
      body: <<1>>,
    )
  multipartkit.name(p) |> should.equal(Some("up"))
  multipartkit.filename(p) |> should.equal(Some("a.bin"))
  multipartkit.content_type(p) |> should.equal(Some("application/octet-stream"))
}

pub fn attachment_part_has_no_name_test() {
  let assert Ok(p) =
    multipartkit.new_part(
      headers: [#("Content-Disposition", "attachment; filename=\"raw.bin\"")],
      body: <<>>,
    )
  multipartkit.name(p) |> should.equal(None)
  multipartkit.filename(p) |> should.equal(None)
}

pub fn part_without_headers_test() {
  let assert Ok(p) = multipartkit.new_part(headers: [], body: <<"x">>)
  multipartkit.name(p) |> should.equal(None)
  multipartkit.content_type(p) |> should.equal(None)
}

pub fn new_part_round_trips_equal_test() {
  // #27 and #29: a built part and the parsed copy compare equal with `==`.
  let assert Ok(original) =
    multipartkit.new_part(
      headers: [
        #("Content-Disposition", "form-data; name=\"a\""),
        #("X-Foo", " spaced"),
        #("X-Trace", "1"),
        #("X-Trace", "2"),
      ],
      body: <<"hello":utf8>>,
    )
  let assert Ok(wire) = multipartkit.encode([original], "BOUNDARY42")
  multipartkit.parse(
    wire,
    "multipart/form-data; boundary=BOUNDARY42",
    multipartkit.default_limits,
  )
  |> should.equal(Ok([original]))
}

pub fn parts_differ_when_header_order_differs_test() {
  let assert Ok(a) =
    multipartkit.new_part(
      headers: [#("X-Trace", "first"), #("X-Trace", "second")],
      body: <<>>,
    )
  let assert Ok(b) =
    multipartkit.new_part(
      headers: [#("X-Trace", "second"), #("X-Trace", "first")],
      body: <<>>,
    )
  should.not_equal(a, b)
}

pub fn escape_name_percent_encodes_quote_cr_and_lf_test() {
  multipartkit.escape_name("a\"b\r\nc\\d")
  |> should.equal("a%22b%0D%0Ac\\d")
  // A lone CR or LF is escaped too, and other text is left alone.
  multipartkit.escape_name("x\ry\nz %22 é")
  |> should.equal("x%0Dy%0Az %22 é")
}

pub fn escaping_keeps_every_character_of_a_long_name_test() {
  // On JavaScript names of more than 256 bytes are escaped 64 bytes at a time, and a character of two to four
  // bytes may start in one block and end in the next.
  use #(character, escaped) <- list.each([
    #("x", "x"),
    #("\"", "%22"),
    #("\\", "\\"),
    #("é", "é"),
    #("日", "日"),
    #("😀", "😀"),
    #("a\"\u{301}", "a%22\u{301}"),
  ])
  use size <- list.each([
    1,
    58,
    59,
    60,
    61,
    62,
    63,
    64,
    65,
    122,
    123,
    124,
    125,
    126,
    127,
  ])
  let text = string.repeat("x", size)
  let name = "ab\"" <> text <> character <> "c\"d"
  assert multipartkit.escape_name(name) == "ab%22" <> text <> escaped <> "c%22d"
  let assert Ok(field) = multipartkit.new_field(name:, value: "")
  assert multipartkit.name(field) == Some(name)
}

pub fn escaped_names_build_parts_that_parse_back_unchanged_test() {
  let name = multipartkit.escape_name("note\r\nX-Injected: 1")
  let filename = multipartkit.escape_name("say \"hi\".txt")
  let assert Ok(field) = multipartkit.new_field(name: name, value: "v")
  let assert Ok(file) =
    multipartkit.new_file(
      name: "upload",
      filename: filename,
      content_type: "text/plain",
      body: <<"f":utf8>>,
    )
  let #(content_type, body) = multipartkit.encode_form([field, file])
  let assert Ok([field_part, file_part]) =
    multipartkit.parse(body, content_type, multipartkit.default_limits)
  multipartkit.name(field_part) |> should.equal(Some("note%0D%0AX-Injected: 1"))
  multipartkit.header(field_part, "x-injected") |> should.equal(Error(Nil))
  multipartkit.filename(file_part) |> should.equal(Some("say %22hi%22.txt"))
}

fn header_value_after_new_part(value: String) -> String {
  let assert Ok(part) = multipartkit.new_part([#("X", value)], <<>>)
  let assert Ok(kept) = multipartkit.header(part, "X")
  kept
}

pub fn new_part_keeps_the_order_of_characters_in_a_value_test() {
  use value <- list.each([
    // A mark after a tab stands alone, and must not move onto the "b".
    "a\t\u{301}b",
    // Three regional indicators: a flag and a letter, in this order only.
    "\u{1F1EF}\u{1F1F5}\u{1F1FA}",
    "\u{1F1EF}\u{1F1F5}\u{1F1FA}\u{1F1F8}\u{1F1EC}", "\u{301}", "\u{200d}a",
    "\u{600}a",
  ])
  assert header_value_after_new_part(value) == value
  assert header_value_after_new_part(" \t" <> value <> "\t ") == value
}

pub fn new_part_trims_spaces_and_tabs_only_test() {
  assert header_value_after_new_part("") == ""
  assert header_value_after_new_part(" ") == ""
  assert header_value_after_new_part("\t \t") == ""
  assert header_value_after_new_part("a \t") == "a"
  assert header_value_after_new_part("a\t") == "a"
  assert header_value_after_new_part(" a\tb ") == "a\tb"
  assert header_value_after_new_part("\u{a0}a\u{a0}") == "\u{a0}a\u{a0}"
}

pub fn allowed_content_types_ignores_ascii_case_only_test() {
  let assert Ok(part) =
    multipartkit.new_part([#("Content-Type", "Image/AZ[\u{301}Z\u{301}")], <<>>)
  assert multipartkit.allowed_content_types(part, ["image/az[\u{301}z\u{301}"])
    == Ok(part)
  // `[` and `{`, and `@` and the backtick, differ as an upper case letter and
  // its lower case one do. The Kelvin sign is no ASCII `k`.
  use #(actual, allowed) <- list.each([
    #("a/[", "a/{"),
    #("a/@", "a/`"),
    #("a/\u{212A}", "a/k"),
    #("a/bc", "a/bd"),
    #("a/bc", "a/bcd"),
  ])
  let assert Ok(part) = multipartkit.new_part([#("Content-Type", actual)], <<>>)
  assert multipartkit.allowed_content_types(part, [allowed])
    == Error(multipartkit.DisallowedContentType(actual))
}
