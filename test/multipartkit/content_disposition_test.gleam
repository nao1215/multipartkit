import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit/should
import multipartkit.{InvalidContentDisposition, InvalidQuotedPair}

pub fn parse_form_data_basic_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("form-data; name=\"title\"")
  parsed.disposition |> should.equal("form-data")
  parsed.name |> should.equal(Some("title"))
  parsed.filename |> should.equal(None)
}

pub fn parse_normalises_disposition_case_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("Form-Data; name=\"title\"")
  parsed.disposition |> should.equal("form-data")
}

pub fn parse_attachment_disposition_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("attachment; filename=\"a.txt\"")
  parsed.disposition |> should.equal("attachment")
  parsed.filename |> should.equal(Some("a.txt"))
}

pub fn parse_form_data_with_filename_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"upload\"; filename=\"photo.jpg\"",
    )
  parsed.name |> should.equal(Some("upload"))
  parsed.filename |> should.equal(Some("photo.jpg"))
}

pub fn parse_quoted_string_with_escapes_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition("form-data; name=\"a\\\"b\\\\c\"")
  parsed.name |> should.equal(Some("a\"b\\c"))
}

pub fn parse_filename_with_spaces_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"upload\"; filename=\"my file.txt\"",
    )
  parsed.filename |> should.equal(Some("my file.txt"))
}

pub fn parse_filename_star_utf8_test() {
  // RFC 5987 example: filename*=UTF-8''r%C3%A9sum%C3%A9.txt
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"file\"; filename*=UTF-8''r%C3%A9sum%C3%A9.txt",
    )
  parsed.filename |> should.equal(Some("résumé.txt"))
}

pub fn parse_filename_star_iso_8859_1_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"file\"; filename*=ISO-8859-1''na%EFve.txt",
    )
  parsed.filename |> should.equal(Some("naïve.txt"))
}

pub fn parse_filename_star_takes_precedence_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"x\"; filename=\"plain.txt\"; filename*=UTF-8''star.txt",
    )
  parsed.filename |> should.equal(Some("star.txt"))
}

pub fn parse_filename_star_unsupported_charset_is_ignored_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"x\"; filename=\"plain.txt\"; filename*=BIG5''something",
    )
  parsed.filename |> should.equal(Some("plain.txt"))
}

pub fn parse_filename_star_invalid_pct_is_ignored_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"x\"; filename*=UTF-8''%ZZbad",
    )
  parsed.filename |> should.equal(None)
}

pub fn parse_unparseable_returns_error_test() {
  let assert Error(InvalidContentDisposition(value)) =
    multipartkit.parse_content_disposition("nope; nope")
  value |> should.equal("nope; nope")
}

pub fn parse_preserves_param_order_test() {
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; gamma=1; beta=\"two\"; alpha=3",
    )
  parsed.parameters
  |> should.equal([#("gamma", "1"), #("beta", "two"), #("alpha", "3")])
}

pub fn parse_rejects_a_repeated_parameter_test() {
  // RFC 6266 §4.1: a repeated parameter makes the value invalid.
  let value = "form-data; name=\"first\"; name=\"second\""
  multipartkit.parse_content_disposition(value)
  |> should.equal(Error(InvalidContentDisposition(value)))
}

pub fn parse_empty_disposition_token_rejected_test() {
  let assert Error(InvalidContentDisposition(_)) =
    multipartkit.parse_content_disposition(";name=x")
}

pub fn parse_tolerates_no_params_test() {
  let assert Ok(parsed) = multipartkit.parse_content_disposition("inline")
  parsed.disposition |> should.equal("inline")
  parsed.name |> should.equal(None)
  parsed.filename |> should.equal(None)
  parsed.parameters |> should.equal([])
}

pub fn parse_filename_empty_quoted_test() {
  // HTML5 unselected file input: filename=""
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; name=\"upload\"; filename=\"\"",
    )
  parsed.filename |> should.equal(Some(""))
}

// Characters that join a separator into one grapheme --------------------------

pub fn quoted_value_that_starts_or_ends_with_a_joining_character_test() {
  use value <- list.each([
    // Combining marks join the quote before them.
    "\u{301}", "\u{301}a", "\u{200d}a", "\u{fe0f}",
    // A prepended mark joins the quote or the backslash after it.
    "\u{600}", "a\u{600}", "\u{600}\u{301}",
  ])
  let header =
    "form-data; name=\"" <> value <> "\"; filename=\"" <> value <> "\""
  let assert Ok(parsed) = multipartkit.parse_content_disposition(header)
  assert parsed.name == Some(value)
  assert parsed.filename == Some(value)
  assert parsed.parameters == [#("name", value), #("filename", value)]
}

pub fn quoted_pair_next_to_a_joining_character_test() {
  let name = fn(quoted) {
    let assert Ok(parsed) =
      multipartkit.parse_content_disposition(
        "form-data; name=\"" <> quoted <> "\"",
      )
    parsed.name
  }
  assert name("\\\u{301}") == Some("\u{301}")
  assert name("a\u{600}\\\"b") == Some("a\u{600}\"b")
  assert name("a\\\"\u{301}b") == Some("a\"\u{301}b")
  assert name("a\\\\\u{301}b") == Some("a\\\u{301}b")
}

pub fn closing_quote_before_a_combining_mark_ends_the_value_test() {
  use value <- list.each([
    "form-data; name=\"a\"\u{301}", "form-data; name=\"a\"\u{301}\"",
    "form-data; name=\"a\"\u{301}; filename=\"b\"",
  ])
  assert multipartkit.parse_content_disposition(value)
    == Error(InvalidContentDisposition(value))
}

pub fn quoted_pair_of_a_line_break_is_invalid_test() {
  // CR LF is one grapheme, but the escape covers the CR only.
  use value <- list.each([
    "form-data; name=\"\\\r\n\"", "form-data; name=\"\\\r\"",
    "form-data; name=\"\\\n\"",
  ])
  assert multipartkit.parse_content_disposition(value)
    == Error(InvalidQuotedPair(value))
}

pub fn quote_with_a_combining_mark_separates_in_an_extended_value_test() {
  use #(value, expected) <- list.each([
    #("UTF-8'\u{301}'a", Some("a")),
    #("UTF-8'en\u{301}'a", Some("a")),
    #("UTF-8'en'\u{301}a", None),
    #("UTF-8'en'\u{301}x'a", None),
    // `bit_array.to_string` drops U+FEFF at the start on JavaScript.
    #("UTF-8''\u{FEFF}a", None),
    #("UTF-8'en", None),
    #("UTF-8", None),
  ])
  let assert Ok(parsed) =
    multipartkit.parse_content_disposition(
      "form-data; filename*=\"" <> value <> "\"",
    )
  assert parsed.filename == expected
}

pub fn long_extended_value_is_decoded_like_a_short_one_test() {
  // On JavaScript values of more than 256 bytes are decoded 64 at a time, and a `%` with
  // its two digits may start at the end of a block.
  use size <- list.each(list.repeat(Nil, 330) |> list.index_map(fn(_, i) { i }))
  let text = string.repeat("x", size)
  use #(end, expected) <- list.each([
    #("%41%42c", Some(text <> "ABc")),
    #("%e2%82%ac", Some(text <> "€")),
    #("%", None),
    #("%4", None),
    #("%%41", None),
    #("%4%41", None),
    #("%41 ", None),
  ])
  let value = "form-data; filename*=\"UTF-8''" <> text <> end <> "\""
  let assert Ok(parsed) = multipartkit.parse_content_disposition(value)
  assert parsed.filename == expected
}

pub fn charset_of_an_extended_value_must_match_as_a_whole_test() {
  use charset <- list.each([
    "",
    "UTF",
    "UTF-",
    "UTF-88",
    "ISO-8859-",
    "ISO-8859-15",
  ])
  let value = "form-data; filename=b; filename*=" <> charset <> "''a"
  let assert Ok(parsed) = multipartkit.parse_content_disposition(value)
  assert parsed.filename == Some("b")
}
