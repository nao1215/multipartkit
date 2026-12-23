# parse_request

Parse a synthetic HTTP `multipart/form-data` request and surface the
fields a server would care about (two text fields plus an image file)
with `multipartkit.field`, `multipartkit.file` and
`multipartkit.allowed_content_types`.

```sh
cd examples/parse_request
gleam run
```

Expected output:

```
title: hello world
notes: hand-rolled
avatar: cat.png (8 bytes)
```

The `parse_upload` function in `src/multipartkit_parse_request.gleam`
shows the pattern: tighten `Limits`, run `multipartkit.parse` with them,
pull required fields with `multipartkit.field` and the file with
`multipartkit.file`, and reject unwanted file types with
`multipartkit.allowed_content_types`. `max_part_bytes` limits the size of
the file.
