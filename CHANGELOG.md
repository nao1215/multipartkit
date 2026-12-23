# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.19.3] - 2026-12-24

### Fixed

- On JavaScript, `escape_name`, `new_field` and `new_file` took time that grew with the square of the length of the name. A name of 256,000 bytes took more than three seconds and now takes less than a tenth of a second.
- On JavaScript, `new_field` and `new_file` were slow in the same way for a name with a long run of spaces inside it.
- On JavaScript, a long `filename*` or `name*` took time that grew with the square of its length to decode. `parse_content_disposition` has no limit on the length, and a value of 500,000 bytes took more than 30 seconds. It now takes less than half a second.
- On JavaScript, `allowed_content_types` took time that grew with the square of the length for a content type with a long run of spaces inside it. 100,000 spaces took seven seconds and now take a few hundredths of a second. The function is also faster for ordinary content types on both targets.
- On JavaScript, `allowed_content_types` accepted a content type with a combining mark right after the first `;`, such as `"image/png;\u{301}"` for `image/png`. It is now `DisallowedContentType`, as on Erlang and in mimetype. A space with a combining mark at the start of a content type is no longer dropped either.
- On Erlang, a quoted `filename*` or `name*` with a combining mark right after the first `'`, such as `"UTF-8'\u{301}'a"`, was ignored. It is now decoded, as on JavaScript. One with a third `'` and a combining mark after the second is now ignored on Erlang too.

### Changed

- Requires mimetype 0.29.3 or later. `infer_content_type` now ignores the bits after the last whole byte of a body, so a PNG image with extra bits at the end is `image/png` on Erlang too, where it was `text/plain`. On Erlang, `"a.html#\u{301}x.png"` is now read as `a.html`, as on JavaScript.

## [0.19.2] - 2026-12-24

### Fixed

- A header value could come back with its characters in a different order. It happened in `parse`, `stream.parse` and `new_part` when the value held a combining mark after a tab or an odd number of flag letters. `"a\t\u{301}b"` came back with the mark on the `b`.
- A quoted `name` or `filename` that starts with a combining mark, such as `"\u{301}a"`, was rejected with `InvalidContentDisposition`, and `new_field` and `new_file` could not build one. A mark that joins the character after it, such as U+0600 before the closing quote, had the same effect. A quoted parameter of a `Content-Type` was rejected in the same way.
- `parse_content_disposition` accepted a backslash before CR LF in a quoted string, and a closing quote with a combining mark on it did not end the value. The first is now `InvalidQuotedPair`, and text after the closing quote is `InvalidContentDisposition`.
- On Erlang, `parse` and `stream.parse` rejected a header value that starts with a combining mark right after the `:` with `InvalidHeader`. JavaScript already accepted it.
- `stream.parse` took time that grew with the square of the number of chunks. A body of 400 KB in chunks of 100 bytes took minutes on JavaScript and now takes a fraction of a second.
- `stream.drain_body` slowed down in the same way for a body with thousands of chunks. It now takes time in proportion to the size.

## [0.19.1] - 2026-12-23

### Fixed

- On JavaScript, `parse` and `stream.parse` threw a `RangeError` for a header name longer than about 9,000 bytes, which the default limits allow, and `new_part` did from about 7,800 bytes. They now read or reject the name as on Erlang.
- On JavaScript, `stream.parse` threw a `RangeError` when one part arrived in more than about 2,500 chunks or the preamble in more than about 1,900. The number of chunks no longer matters.
- On JavaScript, `parse` threw a `RangeError` for a body with more than about 1,250 parts when `max_parts` was raised to allow them. It now returns the parts.
- On JavaScript, the memory used to read a `Content-Disposition` or `Content-Type` grew much faster than its length, and 4,000 parameters took 1.3 GB. It now grows in proportion to the length, and 16,000 parameters take less than 200 MB.
- `stream.parse` returns `BodyTooLarge` for an input with no chunks when `max_body_bytes` is negative, as `parse` does for an empty body. Before, it returned `UnexpectedEndOfInput`.

### Changed

- Requires mimetype 0.29.2 or later. Earlier versions could throw `RangeError` on JavaScript while detecting the type of a part, for example for a body that starts with thousands of spaces.

## [0.19.0] - 2026-12-02

### Added

- `escape_name` writes `"`, CR and LF in a field name or file name as `%22`, `%0D` and `%0A`, as the HTML standard has browsers do, so a name with them can go through `new_field` and `new_file` instead of being rejected.

### Fixed

- `parse` and `stream.parse` report a header line that is not UTF-8, such as a Shift_JIS or Latin-1 filename, as `InvalidHeader(line:)` holding that line with each invalid byte sequence replaced by U+FFFD. Before, the error held `""` for the whole block, so the caller could not tell which header was bad, and an earlier line with another problem was not reported.

## [0.18.0] - 2026-11-23

### Changed

Parsing and building follow RFC 2046 §5.1 and RFC 7578 more closely. Some input that was accepted before is now rejected, so code that builds parts from user input may need to handle more errors.

- `new_file` writes a non-ASCII filename as UTF-8 in the quoted `filename` parameter, as browsers do, and no longer adds a `filename*` parameter or an ASCII fallback with `_`. RFC 7578 §4.2 forbids `filename*` in form data. `parse` still reads `filename*` when a client sends it.
- `encode` returns `InvalidBoundary(boundary)` when a header or body line of a part starts with `--` and the boundary, which RFC 2046 §5.1.1 forbids and a receiver would read as a delimiter. `stream.encode` gives the same error item when it reaches such a line, even across chunks, and `encode_form` draws a new boundary.
- A header name must be printable ASCII without spaces or `:` (RFC 5322 §3.6.8). `new_part` returns `InvalidHeaderName` and `parse` returns `InvalidHeader` for one that is not, such as `Content-Disposition :` with a space before the colon, which another parser could read as `Content-Disposition`.
- `parse` and `stream.parse` unfold a header line that starts with a space or tab into the line before it (RFC 5322 §2.2.3), instead of returning `InvalidHeader`. A continuation line with no header before it is still `InvalidHeader`.
- A parameter given twice, ignoring case, makes a `Content-Type` `InvalidContentType` (RFC 6838 §4.3) and a `Content-Disposition` `InvalidContentDisposition` (RFC 6266 §4.1). Before, the first one was used, so `boundary=a; boundary=b` or `name="a"; name="admin"` could be read differently by another parser.
- Both headers accept an empty parameter (`;;` or a trailing `;`, RFC 9110 §5.6.6). `Content-Disposition` also accepts whitespace around `=` (RFC 6266 §4.1); a `Content-Type` does not (RFC 9110).
- A quoted `boundary` that escapes a control character is `InvalidContentType`, as a quoted `Content-Disposition` value already was `InvalidQuotedPair`.
- A `filename*` or `name*` that cannot be decoded, because it holds a character outside RFC 5987 `attr-char` and `%` escapes, names another charset, or decodes to CR, LF or NUL, is ignored and the plain `filename` or `name` is used (RFC 6266 §4.3). Before, it made the whole body fail with `InvalidContentDisposition`, and characters such as a space were accepted.
- `parse` reads the body up to `max_body_bytes` and reports the first problem in it, as `stream.parse` does. A body over the limit with a bad header before the limit now fails with the header error instead of `BodyTooLarge`.
- The error variants that hold a `String` have labels, like the others: `InvalidContentType(content_type:)`, `InvalidBoundary(boundary:)`, `UnsupportedMediaType(media_type:)`, `InvalidHeader(line:)`, `InvalidContentDisposition(value:)`, `InvalidQuotedPair(value:)` and `DisallowedContentType(content_type:)`. Positional patterns still compile.
- The test suite uses metamon 0.14.0.

### Fixed

- A part whose blank line is also the line break of the next delimiter, as in `--b\r\n\r\n--b--`, has an empty body. Before, its body was the line break.
- `--b --` (padding before the closing `--`) is no longer read as the closing delimiter. RFC 2046 allows padding only after the `--`.
- `parse` and `stream.parse` reject a header line that holds a bare CR or NUL with `InvalidHeader`. Before, the part kept it, and `encode` wrote it back out, where a receiver that ends lines at CR would see an extra header.
- On JavaScript, a `Content-Disposition` or `Content-Type` with a few thousand parameters, a `filename*` with thousands of `%` escapes, or a header value with thousands of trailing spaces overflowed the stack. The repeated-parameter check also stays linear, so such a value costs milliseconds.
- `stream.parse` gave different results for the same input depending on how it was split when a limit was reached: a chunk that crossed `max_body_bytes` hid a header or part error before the limit, and transport padding after a delimiter counted towards `max_part_bytes`. `parse` returned `UnexpectedEndOfInput` where `stream.parse` returned `PartTooLarge` for an unfinished part over the limit. Both now give the same result however the input is split.

## [0.17.0] - 2026-11-23

### Changed

The public API is smaller: the 13 public modules become `multipartkit` and `multipartkit/stream`, and 71 public functions become 29. Code that used the old modules needs updating.

- `multipartkit/error`, `part`, `parser`, `encoder`, `form`, `query`, `validate`, `content_disposition`, `header`, `limit` and `infer` are removed. Their types and functions move to `multipartkit`, and the re-export aliases in `multipartkit` are gone.
- `parse` and `stream.parse` take the limits as a third argument. `parse_with_limits`, `parse_stream` and `parse_stream_with_limits` are removed. `stream.encode` replaces `encode_stream`.
- `Limits` is a plain record and `default_limits` is a constant: write `Limits(..multipartkit.default_limits, max_parts: 10)`. `limit.new`, `new_limits`, `LimitConfigError` and the `max_*` getters are removed. Values below 1 are no longer rejected.
- `encode` takes the parts first: `encode(parts, boundary)`. `encode_form` takes a `List(Part)`.
- The `Form` builder is removed. `new_field(name:, value:)` and `new_file(name:, filename:, content_type:, body:)` return `Result(Part, MultipartError)` and behave like the old `add_field_strict` and `add_file_strict`. The lenient `add_field` and `add_file`, which removed CR, LF and NUL and renamed empty names to `_unnamed_<n>`, are removed, as are `unsafe_add_part` and `FormError`. An empty or whitespace-only name is `EmptyFieldName(name)`, and CR, LF or NUL in a name, filename or content type is `InvalidHeaderValue(header, value)`.
- `part.new(headers:, name:, filename:, content_type:, body:)` becomes `new_part(headers:, body:)`. `name`, `filename` and `content_type` are always read from the headers, as for a parsed part, so the old header synthesis from those arguments is removed, and an unparseable `Content-Disposition` or an empty header name is rejected. Built and parsed parts compare equal with `==`, so `equal_on_wire` and `list_equal_on_wire` are removed.
- `header` returns `Result(String, Nil)` instead of `Option(String)`. `part.headers(part, name)` is removed, and `all_headers` is renamed `headers` (also in `multipartkit/stream`).
- `field` and `file` return `Result` with the behaviour of the old `required_field` and `required_file`, which are removed.
- `validate.has_field` and `validate.max_file_size` are removed. `allowed_content_types` moves to `multipartkit`.
- `content_disposition.parse` becomes `parse_content_disposition` and returns a `ContentDisposition` record with `disposition`, `name`, `filename` and `parameters` fields instead of getters.
- The `infer` module and `add_file_auto` / `add_file_auto_with` are replaced by `infer_content_type(filename, body)`, which tries the extension, then the leading bytes, then returns `application/octet-stream`.
- `header.boundary` and `header.validate_boundary`, `stream.from_datastream` and `stream.to_datastream`, and the `UnsupportedFeature` error variant, which nothing returned, are removed.
- `mimetype` 0.27.0 or later is required.

Before:

```gleam
let form =
  form.new()
  |> form.add_field("title", "hello")
  |> form.add_file("avatar", "cat.png", "image/png", png)
let #(content_type, body) = multipartkit.encode_form(form)
let assert Ok(parts) = multipartkit.parse(body, content_type)
let assert Ok(title) = query.required_field(parts, "title")
let assert Some(avatar) = query.file(parts, "avatar")
let filename = part.filename(avatar)
```

After:

```gleam
let assert Ok(title) = multipartkit.new_field(name: "title", value: "hello")
let assert Ok(avatar) =
  multipartkit.new_file(
    name: "avatar",
    filename: "cat.png",
    content_type: "image/png",
    body: png,
  )
let #(content_type, body) = multipartkit.encode_form([title, avatar])
let assert Ok(parts) =
  multipartkit.parse(body, content_type, multipartkit.default_limits)
let assert Ok(title) = multipartkit.field(parts, "title")
let assert Ok(avatar) = multipartkit.file(parts, "avatar")
let filename = multipartkit.filename(avatar)
```

### Fixed

- `parse` and `stream.parse` return `InvalidQuotedPair` for a `Content-Disposition` that escapes a control character, as documented. Before, they returned `InvalidContentDisposition`.
- A `filename*` or `name*` parameter that decodes to CR, LF or NUL is rejected with `InvalidContentDisposition`, as the quoted form already was.
- A `"` or `\` followed by a combining mark in a name or filename is escaped. Before, it went out unescaped and could end the quoted string early for a receiver that reads bytes.
- `new_part` rejects a header name that starts with a space or tab, which `parse` would read as a folded line.
- A header block with no blank line after it fails with `HeaderTooLarge` once it is over `max_header_bytes`. Before, `stream.parse` kept buffering up to `max_body_bytes`.
- `stream.parse` counts the epilogue of a body with no parts against `max_body_bytes`, as `parse` does.

## [0.16.0] - 2026-11-19

### Fixed

- `parse_stream_with_limits` counts the bytes after the closing delimiter (the epilogue) against `max_body_bytes`, as `parse_with_limits` does. Before, a message one byte over the limit was rejected when the epilogue arrived in the same chunk as the closing delimiter and accepted when it arrived in a later chunk.

### Changed

- GitHub Releases now attach the Hex package tarball, `checksums.txt`, a keyless cosign signature bundle for it and build provenance (`*.intoto.jsonl`). See "Verifying releases" in the README.

## [0.15.0] - 2026-09-10

### Changed

- The minimum Gleam version is now 1.14.0 (was 1.15.0). 1.14.0 builds and tests the package unchanged on both targets, and `gleam_stdlib` 1.0 already requires it. CI tests that floor alongside the latest Gleam 1.x.

## [0.14.0] - 2026-05-31

### Changed

- `multipartkit/infer.content_type_from_filename` and `content_type_from_bytes` are no longer no-ops: they now resolve well-known extensions and magic-byte signatures by delegating to `nao1215/mimetype`, returning `Some(mime)` for recognised input (`"a.png"` -> `Some("image/png")`, a PNG header -> `Some("image/png")`) and `None` otherwise. `nao1215/mimetype` is added as a runtime dependency. A new `infer.builtin_inferer()` wires these helpers into an `Inferer` so `form.add_file_auto_with(form, ..., infer.builtin_inferer())` gets built-in inference; `infer.default_inferer()` is intentionally kept a no-op so `add_file_auto` still falls through to `application/octet-stream` and never changes a content type implicitly. This reverses the v0.13.0 (#52) decision to ship these helpers as documented no-ops. (#59)

### Fixed

- `multipartkit/form.add_field` no longer lets an empty (or stripped-to-empty / whitespace-only) `name` reach the wire as `Content-Disposition: form-data; name=""`. The lenient builder now renames such a part to a generated `"_unnamed_<n>"` placeholder (where `<n>` is the part's zero-based position), so the observable `name` is never `Some("")` and the part stays RFC 7578-addressable. The placeholder is position-based, not collision-proof against a caller who also supplies a literal `"_unnamed_<k>"`. Callers that want bad names surfaced as a typed error rather than renamed should use `add_field_strict`. (#57, #58)

## [0.13.0] - 2026-05-20

### Documentation

- `multipartkit/infer.content_type_from_filename` and `content_type_from_bytes` docstrings, and the README "Pluggable content-type inference" bullet, now state explicitly that these top-level helpers are **default no-ops** of the pluggable inference interface and always return `None`; callers wanting real inference must wire an `Inferer` (e.g. backed by `nao1215/mimetype`) into `form.add_file_auto_with`. (#52)

### Added

- `multipartkit/form.add_field_strict` and `add_file_strict` now reject empty or whitespace-only `name` with the new `Error(EmptyFieldName(value:))` variant, aligning with RFC 7578 §4.2 which requires the `Content-Disposition` `name` parameter to be the field name; the non-strict `add_field` / `add_file` keep their existing silent-accept behaviour for backward compatibility. (#51)

### Changed

- `multipartkit/content_disposition.parse` now enforces RFC 7230 §3.2.6 `quoted-pair` strictly: a `\X` whose `X` is outside `HTAB / SP / VCHAR / obs-text` (for example `NUL`, `CR`, `LF`, or any other ASCII control byte) is rejected with the new `Error(InvalidQuotedPair(_))` instead of silently dropping the backslash, blocking `NUL`-smuggling into the decoded `name` / `filename`. (#50)

## [0.12.0] - 2026-05-11

### Changed

- `multipartkit/form.add_field`, `add_file`, `add_field_strict`, and
  `add_file_strict` now have labelled arguments (`name:`, `value:`,
  `filename:`, `content_type:`, `body:`) so builder chains read like
  the rest of the Gleam ecosystem. Source-compatible: existing
  positional callers continue to work unchanged. (#47)

## [0.11.0] - 2026-05-09

### Documentation

- README gains a `## Security notes` section with two callouts:
  (a) `part.filename` returns the client-supplied filename
  unsanitised, and naive `simplifile.write("./uploads/" <> filename,
  bytes)` is exposed to path traversal — the section shows a
  basename-style sanitiser and the strongly-preferred content-hash
  alternative; (b) the form-builder strip behaviour and the
  strict-variant escape hatch (cross-references the
  `add_field_strict` / `add_file_strict` entry below). Comparable
  Node / Go libraries (busboy, gorilla/mux multipart) explicitly
  warn; this brings multipartkit in line. (#42)

### Added

- **`multipartkit/form`**: `add_field_strict` and `add_file_strict`
  are the typed-error counterparts of the existing
  `add_field` / `add_file`. The non-strict variants silently strip
  CR / LF / NUL bytes from the values that flow into header lines
  (so `add_field("name\n", _)` produces a part with `name=""`,
  and `add_file(_, "fi\nle.png", _, _)` concatenates the two
  halves into the *different valid filename* `"file.png"` — the
  authorisation-relevant identifier change described in #41).
  The strict variants surface the bad input as
  `Error(NameContainsControlBytes(value:))` /
  `Error(FilenameContainsControlBytes(value:))` /
  `Error(ContentTypeContainsControlBytes(value:))` so callers
  passing user-typed or upstream data can render an actionable
  error rather than producing the wrong wire silently. Add the
  matching `FormError` type (re-exported from the top-level
  `multipartkit` module). The existing non-strict variants keep
  their void return for backward compatibility, with doc-comments
  updated to point at the strict counterparts. (#40, #41)
- Property-based and metamorphic tests using
  [metamon](https://github.com/nao1215/metamon) covering
  `multipartkit.encode_form` ↔ `multipartkit.parse` and the
  `multipartkit/form` builder. Lives in
  `test/multipartkit_metamon_test.gleam`. Highlights: the
  encode-then-parse round-trip preserves field count, name, and
  value for safe (alphanumeric) inputs; `query.field` and
  `query.fields` agree on the registration order for duplicate
  names; file parts round-trip name / filename / content-type /
  body byte-exact; `add_field` body equals `<<value:utf8>>`;
  `add_file` preserves byte-exact body of arbitrary `BitArray`;
  CR / LF / NUL injection in `name` / `filename` is silently
  stripped (pinning the existing #28-fix sanitization until #40 /
  #41 switch this to a typed error); empty form parses to the
  empty part list. The round-trip generators use `no_edges` so the
  CR / LF strip behaviour is exercised explicitly rather than as a
  silent edge.

## [0.10.0] - 2026-05-08

### Fixed
- **`part.new/5`** now synthesises the `Content-Disposition` and / or
  `Content-Type` headers on the way through the constructor when the
  caller passes `name` / `filename` / `content_type` cache values without
  the matching header entry in `headers`. Previously those parameters
  were stored as memos only — the encoded wire image omitted the
  corresponding header lines, so a `multipartkit.encode |> parse`
  round-trip dropped `name`, `filename`, and `content_type` to `None`.
  The synthesised `Content-Disposition` value uses the same shape that
  `multipartkit/form.add_field` and `add_file` emit (legacy
  `filename="..."` for ASCII filenames, RFC 5987 `filename*=UTF-8''...`
  with an ASCII fallback for non-ASCII filenames). When the relevant
  header is already present in `headers`, the caller's explicit value
  wins — synthesis does not duplicate or replace it. The existing CRLF
  / NUL guard now also applies to `name`, `filename`, and `content_type`
  because they may be promoted to header values; offending inputs
  surface as `Error(InvalidHeaderValue("Content-Disposition" |
  "Content-Type", value))` rather than silently emitting an off-spec
  wire image. (#37)

## [0.9.0] - 2026-05-08

### Security
- **`encoder.encode/2` and `multipartkit.encode/2` now validate the
  caller-supplied boundary** against RFC 2046 §5.1.1 before producing
  bytes. Previously the encoder accepted any `String` and emitted the
  raw bytes verbatim, so a caller who built the boundary from data
  (request id, user-agent fragment, etc.) could produce a wire image
  whose framing bytes contain `CR` / `LF` / `--BOUNDARY` collisions and
  splice forged headers ahead of the first real part. This release adds
  the encode-side companion to the existing `Part.new/5` header guard
  (#28): the validator that already lived in `multipartkit/header` (and
  that the *parse* path consulted) is now wired into the *encode* path
  too — one source of truth, one rejection set.
  `encoder.encode_stream/2` surfaces the same diagnostic on the first
  emission of the returned yielder. (#34)

### Changed
- **Breaking (`encoder.encode/2`, `multipartkit.encode/2`)**: now
  return `Result(BitArray, MultipartError)` instead of `BitArray`.
  Callers updating: `let assert Ok(body) = multipartkit.encode(b, ps)`
  for the legacy signature when the boundary is hard-coded. Boundaries
  generated by `encode_form` / `generate_boundary` always pass the
  validator, so internal use sites are unaffected. (#34)

### Added
- **`multipartkit/header.validate_boundary/1`** is now part of the
  public API. Useful when callers want to validate a boundary
  independently of the encode call (e.g. to surface the diagnostic
  earlier in a request pipeline). The same predicate gates both the
  parse-side `header.boundary/1` and the encode-side `encoder.encode/2`,
  so "would parse round-trip this?" and "will encode emit this?" agree.
  (#34)

## [0.8.0] - 2026-05-07

### Added
- **`part.equal_on_wire/2`** and **`part.list_equal_on_wire/2`** —
  structural equality predicates that compare two `Part` values (or
  two `Part` lists) by their wire-level content. The comparison
  preserves header order and uses case-sensitive header-name
  matching (mirroring RFC 7578 §4.2), and intentionally ignores the
  convenience cache fields (`name`, `filename`, `content_type`)
  because those are derived from the headers and may differ between
  a `Part.new/5`-constructed value and a parsed `Part` even when
  the wire image is byte-identical. Previously, every consumer that
  wanted "do these encode to the same bytes?" had to project to
  `(all_headers, body)` themselves; multipartkit now owns that
  equality so the right RFC interpretation lives in one place and
  consumers can keep the projection out of property-test code. (#27)

### Fixed
- **`Part.new/5` now strips RFC 7230 §3.2.4 OWS** (space and
  horizontal tab) from the surrounding edges of every header value
  at construction time, mirroring what the parser does on the wire
  side. Previously, `Part.new(headers: [#("X-Foo", " spaced")], ...)`
  stored the value verbatim, but `encode → parse` produced
  `Some("spaced")` — the in-memory `Part` was no longer equal to
  itself across a wire round-trip. This was a property-test
  reliability problem (`forall_round_trip` would always fail) and
  forced consumers to wrap `Part` equality with a normalising
  projection. Whitespace *inside* a value (between tokens) is part
  of the data and is preserved verbatim. The constructor uses an
  RFC-7230-specific OWS predicate (only `0x20` and `0x09`) rather
  than `string.trim`, which would also strip Unicode whitespace.
  This is a behaviour change for `Part` values that explicitly
  carried surrounding whitespace; the wire image already lost that
  data — the in-memory model now matches. (#29)

### Security
- **multipart CRLF / NUL injection in `Part.new/5`** —
  `multipartkit/part.new/5` now validates header names and values
  before constructing a `Part` and returns
  `Result(Part, MultipartError)` instead of `Part`. Header values
  containing `\r`, `\n`, or NUL are rejected with
  `Error(InvalidHeaderValue(name, value))`; header names containing
  any of those bytes or a `:` are rejected with
  `Error(InvalidHeaderName(name))`. Previously, an attacker who
  controlled a header value could smuggle additional header lines
  into the encoded wire image — the multipart variant of CRLF
  response splitting (RFC 9110 §5.5 disallows these bytes in
  `field-value`). Two new variants in `MultipartError`,
  `InvalidHeaderName` and `InvalidHeaderValue`, surface the rejection.
  Internal callers (`form.add_field`, `form.add_file*`,
  `parser.parse`) already sanitise or pre-validate their input and
  use a new `@internal` `part.unchecked_new` helper that skips the
  check; no behaviour change for callers of the `form` builder. (#28)

### Breaking change (security fix)
- `Part.new/5` signature is now
  `Result(Part, MultipartError)` instead of `Part`. Existing
  call sites must `use part <- result.try(part.new(...))` (or
  `let assert Ok(part) = part.new(...)` when input is statically
  safe). The bug closed by this change is severe enough to justify
  a major bump on its own.

## [0.7.0] - 2026-05-06

### Fixed
- `multipartkit.parse/2` (and the streaming parser, which shares the
  same delimiter scanner) now accepts RFC 2046 §5.1.1
  `transport-padding` — `*LWSP-char` (spaces or tabs) between the
  boundary token and the trailing CRLF/LF (or `--` for the closing
  delimiter). Previously the scanner only matched `--<boundary>\r\n`
  exactly, so a body whose opening delimiter was `--BND  \r\n`
  parsed as `Ok([])` (empty multipart) and silently swallowed every
  part. Cross-vendor wires routinely arrive with non-zero padding
  (some HTTP intermediaries inject it for line-length normalisation),
  so the scanner now follows the RFC. The same change covers the
  inter-part delimiter and the close-delimiter
  (`--<boundary>--<padding>\r\n`). (#24)

## [0.6.0] - 2026-05-05

### Documentation

- **readme**: extend the Quick start snippet with `part.body(avatar)` and
  print the byte size of the parsed file part. New users no longer have
  to grep `multipartkit/part` to find the BitArray accessor. The
  `examples/quick_start` source is updated in lockstep so the
  README/example byte-equality check still passes. (#21)

## [0.5.0] - 2026-05-04

### Documentation

- **readme**: `gleam add multipartkit` is the only step on the main
  install path now. The extra `gleam add gleam_yielder` line moved into
  the streaming-specific section, where it is actually needed. (#18)

### Changed

- **query**: `query.field` now wraps `query.required_field` so the
  find-the-text-field-and-decode-utf8 logic only exists once. The
  result is funneled through `option.from_result` to satisfy glinter's
  `thrown_away_error` rule. Public behavior unchanged. (#18)

## [0.4.0] - 2026-04-30

### Added

- **Golden wire fixtures for the encoder, parser, and streaming
  parser** in `test/multipartkit/golden_fixtures_test.gleam`. Each
  fixture pins the exact bytes of a representative multipart body
  and asserts the property called out in the issue:
  - canonical form-data with a text field plus a binary file part
  - non-ASCII filenames using RFC 5987 `filename*` (parser prefers
    `*=` over the legacy fallback per RFC 5987 §3.2.2)
  - the streaming parser is invariant under chunk-split shape
    (single chunk, byte-by-byte, split inside a header block, split
    inside a part body)
  - malformed inputs whose error variant (`UnexpectedEndOfInput`,
    `InvalidContentDisposition`) is part of the contract
  Closes a gap where wire-formatting shifts (header order, quoting
  style, CRLF placement, `filename*` precedence) could land without
  a single per-property assertion noticing. (#11)

### Changed

- **Streaming parser stabilises with chunked body emission and
  incremental `max_part_bytes`**. `StreamPart.body` now surfaces large
  parts as a sequence of fixed-size `Ok(BitArray)` items (up to ~64 KiB
  each) instead of a single buffered chunk, so consumers can fold over
  a multi-megabyte part without first materialising the entire body as
  one application-level `BitArray` (small parts still fit in a single
  chunk, and `stream.drain_body` continues to fold the yielder back
  into one buffer). `parse_stream` and `parse_stream_with_limits` also
  enforce `max_part_bytes` incrementally during body parsing — an
  oversized single part is now rejected at the chunk that crosses the
  per-part limit, not after the whole part has been buffered.
  `stream.from_part` adapts buffered parts into the same chunked
  yielder shape so that mixed pipelines see a uniform body surface.
  README and the `streaming_parse` example are updated and the
  "single buffered chunk" caveat has been removed. (#7)

- **`Limits`, `Part`, `StreamPart`, and `ContentDisposition` are now
  `pub opaque type` (BREAKING)**. Direct constructor calls
  (`Limits(...)`, `Part(...)`, `StreamPart(...)`,
  `ContentDisposition(...)`) and field-access expressions
  (`limits.max_body_bytes`, `the_part.body`, `parsed.disposition`,
  etc.) no longer compile from outside the defining module. The
  representation can now evolve without breaking external pattern
  matches. Migration paths:

  - `Limits` — construct with `limit.new(max_body_bytes:,
    max_part_bytes:, max_parts:, max_header_bytes:)` (returns
    `Result(Limits, LimitConfigError)`) or `limit.default_limits()`.
    Read fields via the `limit.max_body_bytes/1`,
    `limit.max_part_bytes/1`, `limit.max_parts/1`, and
    `limit.max_header_bytes/1` accessors that already shipped in
    v0.3.0.
  - `Part` — construct with `part.new(headers:, name:, filename:,
    content_type:, body:)`. Read fields via `part.all_headers/1`,
    `part.name/1`, `part.filename/1`, `part.content_type/1`, and
    `part.body/1`. The existing `part.header/2` and `part.headers/2`
    case-insensitive header lookups are unchanged.
  - `StreamPart` — receive from `stream.parse_stream` /
    `stream.from_part`; inspect via `stream.all_headers/1`,
    `stream.name/1`, `stream.filename/1`, `stream.content_type/1`,
    and `stream.body/1`.
  - `ContentDisposition` — receive from
    `content_disposition.parse/1`; inspect via
    `content_disposition.disposition/1`,
    `content_disposition.name/1`, `content_disposition.filename/1`,
    and `content_disposition.params/1`.

  README and examples are updated to use the accessors. (#8)

## [0.3.0] - 2026-04-30

### Added

- **limit**: validated `Limits` builder `limit.new(...)` returns
  `Result(Limits, LimitConfigError)` and rejects non-positive values
  through the `NonPositiveLimit(field:, given:)` variant. Field
  accessor functions (`max_body_bytes`, `max_part_bytes`, `max_parts`,
  `max_header_bytes`) provide a stable inspection surface ahead of
  the `Limits` type being closed. The top-level facade re-exports
  the type and builder as `multipartkit.LimitConfigError` and
  `multipartkit.new_limits`. Direct `Limits(...)` construction stays
  available so this is non-breaking, but the runnable examples now
  use the validated builder. (#10)

## [0.2.0] - 2026-04-29

### Fixed

- **`form.add_file` / `form.add_file_auto`** now emit the RFC 5987 §3.2.1
  `filename*=UTF-8''<percent-encoded>` form (alongside a sanitised legacy
  `filename="<ascii-fallback>"`) when the filename contains bytes outside
  the printable US-ASCII range. Previously, non-ASCII filenames were
  emitted verbatim inside the legacy `filename="..."`, producing a
  `Content-Disposition` value that violates RFC 7230 §3.2.4 and gets
  mangled or rejected by strict HTTP intermediaries (cowboy, nginx, Go
  `net/http`, browsers proxying uploads, …). ASCII-only filenames
  continue to emit the legacy form unchanged. The non-ASCII fallback
  legacy form replaces each non-ASCII grapheme with `_`. Round-tripping
  through `parser.parse` recovers the original filename via the existing
  RFC 5987 decoder in `content_disposition.parse`. (#4)

## [0.1.0] - 2026-04-29

First public release.

### Added

- Project scaffold: Gleam package metadata, cross-target CI workflows,
  release automation, `just` recipes, mise toolchain management, and
  contributor-facing project documents.
- Full implementation of the v0.1.0 multipart API:
  - `multipartkit/parser` — full-body parser (`parse`,
    `parse_with_limits`)
  - `multipartkit/encoder` — `encode`, `encode_form`, `encode_stream`
  - `multipartkit/stream` — lazy streaming parser
    (`parse_stream`, `parse_stream_with_limits`) with incremental
    `max_body_bytes` enforcement and bounded per-part memory
  - `multipartkit/form` — opaque `Form` builder with `add_field`,
    `add_file`, `add_file_auto`, `add_file_auto_with`,
    `unsafe_add_part`, `parts`
  - `multipartkit/query` — `field`, `required_field`, `fields`, `file`,
    `required_file`, `files`, `names`
  - `multipartkit/validate` — `has_field`, `max_file_size`,
    `allowed_content_types`
  - `multipartkit/content_disposition` — RFC 5987 / RFC 8187
    `filename*` decoding (UTF-8 and ISO-8859-1)
  - `multipartkit/header` — `boundary` extraction with the documented
    error priority
  - `multipartkit/limit` — `Limits` and `default_limits`
  - `multipartkit/infer` — pluggable `Inferer` (default `None`); wire
    `nao1215/mimetype` or another inferer via `add_file_auto_with`
- 136 unit tests passing on both Erlang/BEAM and JavaScript targets.

### Security

- `form.add_field` / `add_file` / `add_file_auto` / `add_file_auto_with`
  silently strip CR, LF, and NUL from the `name`, `filename`, and
  `content_type` parameters to prevent header injection. The cached
  `name` / `filename` / `content_type` on the resulting `Part` reflect
  the sanitized values, so `form.parts` and a parse-after-encode
  round-trip agree. Use `unsafe_add_part` if byte-exact preservation is
  required.

### Documentation

- Four runnable examples under `examples/` — `quick_start`,
  `parse_request`, `streaming_parse`, and `mimetype_inference`. The
  `just examples` recipe builds and runs them all under
  `--warnings-as-errors`; CI runs the same recipe on every push.
- README written as a user-facing front door: badges, install,
  quick-start, examples table, and an explicit streaming caveat for
  v0.1.0. The README quick-start snippet is pinned to the
  `examples/quick_start` source via `scripts/check_readme_snippet.sh`,
  enforced by CI.

[0.1.0]: https://github.com/nao1215/multipartkit/releases/tag/v0.1.0
