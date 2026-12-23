import gleam/list
import gleam/option.{Some}
import gleam/string
import metamon
import metamon/generator
import multipartkit
import support

// ---------- form encode → parse round-trip ----------

// Alphanumeric strings have no control bytes or blank edge cases, so
// `new_field` accepts every name. The rejection is covered by its own
// properties below.
fn safe_field_name_generator() -> generator.Generator(String) {
  generator.string(
    of: generator.Alphanumeric,
    length: generator.range(from: 1, to: 8),
  )
}

fn safe_value_generator() -> generator.Generator(String) {
  generator.string(
    of: generator.Alphanumeric,
    length: generator.range(from: 0, to: 16),
  )
}

pub fn form_with_one_field_round_trips_test() -> Nil {
  metamon.forall(
    generator.tuple2(safe_field_name_generator(), safe_value_generator()),
    fn(pair) {
      let #(name, value) = pair
      let f = [] |> support.add_field(name, value)
      let #(content_type, body) = multipartkit.encode_form(f)
      let assert Ok(parts) =
        multipartkit.parse(body, content_type, multipartkit.default_limits)
      assert list.length(parts) == 1
      assert multipartkit.field(parts, name) == Ok(value)
    },
  )
}

pub fn form_with_multiple_fields_preserves_count_test() -> Nil {
  metamon.forall(
    generator.list_of(
      generator.tuple2(safe_field_name_generator(), safe_value_generator()),
      length: generator.range(from: 0, to: 5),
    ),
    fn(entries) {
      let f =
        list.fold(over: entries, from: [], with: fn(acc, entry) {
          let #(name, value) = entry
          support.add_field(acc, name, value)
        })
      let #(content_type, body) = multipartkit.encode_form(f)
      let assert Ok(parts) =
        multipartkit.parse(body, content_type, multipartkit.default_limits)
      assert list.length(parts) == list.length(entries)
    },
  )
}

pub fn form_field_lookup_returns_first_for_duplicate_names_test() -> Nil {
  metamon.forall(
    generator.tuple2(
      safe_field_name_generator(),
      generator.tuple2(safe_value_generator(), safe_value_generator()),
    ),
    fn(input) {
      let #(name, values) = input
      let #(value_a, value_b) = values
      let f =
        []
        |> support.add_field(name, value_a)
        |> support.add_field(name, value_b)
      let #(content_type, body) = multipartkit.encode_form(f)
      let assert Ok(parts) =
        multipartkit.parse(body, content_type, multipartkit.default_limits)
      // `field` returns the first matching value; `fields` returns
      // both in registration order.
      assert multipartkit.field(parts, name) == Ok(value_a)
      assert multipartkit.fields(parts, name) == [value_a, value_b]
    },
  )
}

pub fn form_file_round_trips_name_filename_content_type_test() -> Nil {
  metamon.forall(
    generator.tuple2(
      safe_field_name_generator(),
      generator.tuple2(
        generator.string(
          of: generator.Alphanumeric,
          length: generator.range(from: 1, to: 8),
        ),
        generator.bit_array(bytes: generator.range(from: 0, to: 16)),
      ),
    ),
    fn(input) {
      let #(name, rest) = input
      let #(filename_stem, body) = rest
      let filename = filename_stem <> ".bin"
      let content_type = "application/octet-stream"
      let f = [] |> support.add_file(name, filename, content_type, body)
      let #(boundary_ct, encoded) = multipartkit.encode_form(f)
      let assert Ok(parts) =
        multipartkit.parse(encoded, boundary_ct, multipartkit.default_limits)
      let assert [single_part] = parts
      assert multipartkit.name(single_part) == Some(name)
      assert multipartkit.filename(single_part) == Some(filename)
      assert multipartkit.content_type(single_part) == Some(content_type)
      assert multipartkit.body(single_part) == body
    },
  )
}

// ---------- header-breaking bytes are rejected (#40, #41) ----------

pub fn new_field_rejects_breaking_bytes_in_name_test() -> Nil {
  metamon.forall(
    generator.tuple2(
      generator.element_of(["\n", "\r", "\r\n", "\u{0}"]),
      safe_value_generator(),
    ),
    fn(input) {
      let #(injected, value) = input
      let name = "safe" <> injected <> "name"
      assert multipartkit.new_field(name:, value:)
        == Error(multipartkit.InvalidHeaderValue("Content-Disposition", name))
    },
  )
}

pub fn new_file_rejects_breaking_bytes_in_filename_test() -> Nil {
  metamon.forall(
    generator.element_of(["\n", "\r", "\r\n", "\u{0}"]),
    fn(injected) {
      let filename = "safe" <> injected <> "name.txt"
      assert multipartkit.new_file("field", filename, "text/plain", <<"x":utf8>>)
        == Error(multipartkit.InvalidHeaderValue(
          "Content-Disposition",
          filename,
        ))
    },
  )
}

// ---------- values with any character ----------

/// Characters that join the one before or after them into one grapheme, with
/// the ones that have a meaning in a header.
fn joining_text_generator() -> generator.Generator(String) {
  generator.list_of(
    generator.element_of([
      "a", "B", " ", "\t", ";", "=", ":", "\"", "\\", "%", "\u{301}", "\u{200d}",
      "\u{600}", "\u{fe0f}", "\u{1F1EF}", "\u{1F1F5}", "\u{1100}", "\u{1161}",
      "\u{1F468}",
    ]),
    length: generator.range(from: 0, to: 10),
  )
  |> generator.map(string.concat)
}

pub fn header_value_between_letters_is_kept_test() -> Nil {
  metamon.forall(joining_text_generator(), fn(text) {
    let value = "a" <> text <> "b"
    let assert Ok(part) = multipartkit.new_part([#("X", value)], <<>>)
    assert multipartkit.header(part, "X") == Ok(value)
    let assert Ok(body) = multipartkit.encode([part], "b")
    assert multipartkit.parse(
        body,
        "multipart/mixed; boundary=b",
        multipartkit.default_limits,
      )
      == Ok([part])
  })
}

pub fn any_name_and_filename_round_trip_test() -> Nil {
  metamon.forall(
    generator.tuple2(joining_text_generator(), joining_text_generator()),
    fn(input) {
      let #(text, filename) = input
      // The name must not be blank.
      let name = text <> "\u{301}"
      let assert Ok(part) =
        multipartkit.new_file(name:, filename:, content_type: "a/b", body: <<>>)
      assert multipartkit.name(part) == Some(name)
      assert multipartkit.filename(part) == Some(filename)
      let #(content_type, body) = multipartkit.encode_form([part])
      assert multipartkit.parse(body, content_type, multipartkit.default_limits)
        == Ok([part])
    },
  )
}

// ---------- part body preservation ----------

pub fn add_field_body_is_utf8_of_value_test() -> Nil {
  metamon.forall(safe_value_generator(), fn(value) {
    let f = [] |> support.add_field("name", value)
    let assert [single_part] = f
    assert multipartkit.body(single_part) == <<value:utf8>>
  })
}

pub fn add_file_preserves_byte_exact_body_test() -> Nil {
  let bodies = generator.bit_array(bytes: generator.range(from: 0, to: 32))
  metamon.forall(bodies, fn(bytes) {
    let f =
      []
      |> support.add_file(
        "field",
        "file.bin",
        "application/octet-stream",
        bytes,
      )
    let assert [single_part] = f
    assert multipartkit.body(single_part) == bytes
  })
}

// ---------- empty form ----------

pub fn empty_form_parses_to_empty_part_list_test() -> Nil {
  let f = []
  let #(content_type, body) = multipartkit.encode_form(f)
  let assert Ok(parts) =
    multipartkit.parse(body, content_type, multipartkit.default_limits)
  assert parts == []
}
