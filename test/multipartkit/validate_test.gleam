import gleam/list
import gleam/option.{type Option, None, Some}
import gleeunit/should
import multipartkit.{type Part, DisallowedContentType}

fn build_part(content_type: Option(String)) -> Part {
  let headers = case content_type {
    Some(value) -> [#("Content-Type", value)]
    None -> []
  }
  let assert Ok(p) = multipartkit.new_part(headers:, body: <<>>)
  p
}

pub fn allowed_content_types_match_test() {
  let p = build_part(Some("image/png"))
  let assert Ok(_) = multipartkit.allowed_content_types(p, ["image/png"])
}

pub fn allowed_content_types_match_case_insensitive_test() {
  let p = build_part(Some("Image/PNG"))
  let assert Ok(_) = multipartkit.allowed_content_types(p, ["image/png"])
}

pub fn allowed_content_types_strips_parameters_test() {
  let p = build_part(Some("text/plain; charset=utf-8"))
  let assert Ok(_) = multipartkit.allowed_content_types(p, ["text/plain"])
}

pub fn allowed_content_types_disallowed_test() {
  let p = build_part(Some("application/octet-stream"))
  multipartkit.allowed_content_types(p, ["image/png", "image/jpeg"])
  |> should.equal(Error(DisallowedContentType("application/octet-stream")))
}

pub fn allowed_content_types_with_no_content_type_test() {
  let p = build_part(None)
  multipartkit.allowed_content_types(p, ["image/png"])
  |> should.equal(Error(DisallowedContentType("")))
}

pub fn semicolon_with_a_combining_mark_starts_no_parameters_test() {
  // mimetype rejects these values too. The marks are two, three and four
  // bytes long.
  use value <- list.each([
    "image/png;\u{301}", "image/png;\u{301}a=b", "image/png;\u{903}",
    "image/png;\u{200d}", "image/png;\u{101fd}", "image/png;\u{301};a=b",
    "image/png;\u{301};\u{301};a=b",
  ])
  let part = build_part(Some(value))
  assert multipartkit.allowed_content_types(part, ["image/png"])
    == Error(DisallowedContentType(value))
  assert multipartkit.allowed_content_types(part, [value]) == Ok(part)
  let png = build_part(Some("image/png"))
  assert multipartkit.allowed_content_types(png, [value])
    == Error(DisallowedContentType("image/png"))
}

pub fn semicolon_before_any_other_character_starts_the_parameters_test() {
  use value <- list.each([
    "image/png;", "image/png;;", "image/png; \u{301}", "image/png;é",
    "image/png;\u{2ff}", "image/png;\u{370}", "image/png;日", "image/png;😀",
    "image/png;a;\u{301}", "image/png;a=\"\u{301}\"",
  ])
  let part = build_part(Some(value))
  assert multipartkit.allowed_content_types(part, ["image/png"]) == Ok(part)
}

pub fn joined_semicolon_is_part_of_the_media_type_test() {
  let part = build_part(Some("a;\u{301}b;\u{301}c;d"))
  assert multipartkit.allowed_content_types(part, ["a;\u{301}b;\u{301}c"])
    == Ok(part)
  use other <- list.each([
    "a",
    "a;\u{301}b",
    "a\u{301}b;\u{301}c",
    "a;\u{301}b;d",
  ])
  assert multipartkit.allowed_content_types(part, [other])
    == Error(DisallowedContentType("a;\u{301}b;\u{301}c;d"))
}

pub fn space_with_a_combining_mark_is_not_trimmed_from_a_media_type_test() {
  let part = build_part(Some(" \u{301}a/b"))
  assert multipartkit.allowed_content_types(part, ["\u{301}a/b"])
    == Error(DisallowedContentType(" \u{301}a/b"))
  assert multipartkit.allowed_content_types(part, [" \t \u{301}a/b ;c"])
    == Ok(part)
  // A tab or a line break does not join the mark.
  let part = build_part(Some("\u{301}a/b"))
  assert multipartkit.allowed_content_types(part, [" \t\u{301}a/b"]) == Ok(part)
}
