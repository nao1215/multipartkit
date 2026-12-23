# Testing

`just ci` runs everything below except the nightly job and mutation testing. Tests run on the Erlang and JavaScript targets, on the Gleam floor (1.14.0, OTP 27, Node 22) and on the latest Gleam 1.x.

## Examples and unit tests

`test/multipartkit/*_test.gleam` checks the parser, the streaming parser, the encoder, the part builders, `Content-Disposition`, limits and queries, one area per file. `test/multipartkit/parser_test.gleam` also reads names and file names that a browser escaped as the HTML standard says (`%22`, `%0D`, `%0A`). `test/multipartkit/golden_fixtures_test.gleam` pins the exact bytes of representative messages, and each fixed bug keeps its reproduction in a `regression_*_test.gleam` file or next to the related tests. `test/readme_test.gleam` runs the second README example and the examples in the doc comments. `just examples` builds and runs every program under `examples/`, and `just check-readme` keeps the README quick start equal to `examples/quick_start`.

## Public API

`test/public_api.txt` lists every public type, constructor, constant and function signature, written by `scripts/public_api.py` from `gleam export package-interface`. CI runs `just public-api-check`, which fails when the API no longer matches the file, so a removed function, a changed signature or a new constructor shows up in review. After an intended change, run `just public-api-update` and commit the file.

## Generated properties

`test/multipartkit_metamon_test.gleam` uses metamon: an encoded form parses back to the same fields, files, filenames and content types, field order and duplicates survive, and names or filenames with CR / LF / NUL are rejected. Header values, names and filenames made of characters that join their neighbours into one grapheme, such as combining marks and flag letters, come back unchanged.

## Differential testing

`test/multipartkit/stream_differential_test.gleam` compares the buffered parser (`multipartkit.parse`) with the streaming parser (`stream.parse`), two implementations of the same grammar. For random forms whose file bodies are full of CR, LF, `--` and delimiter prefixes, cut into random chunk sizes, both must return the same parts. The same holds for damaged messages (a byte range dropped or a byte inserted), where both must fail with the same error, and with every limit set one below, at and one above what the message needs. A second generator writes messages by hand from the pieces of the RFC 2046 grammar that `encode_form` never writes: LF-only lines, transport padding, preambles, epilogues, folded and malformed headers and empty bodies. Those are compared at the default limits, at random small limits, and between two different splits of the same input. This test found that the streaming parser ignored the epilogue for `max_body_bytes` when it arrived in a later chunk, and that with small limits the result depended on the split: a body over `max_body_bytes` with an earlier problem, transport padding counted as part body, and an unfinished part over `max_part_bytes`.

## Boundary tables

`test/multipartkit/char_class_test.gleam` walks every ASCII code point through the RFC 5987 `attr-char` set (which characters a `filename*` value may hold), the hex digits after its `%`, the RFC 7230 `quoted-pair` grammar, and the quoted `filename` that `new_file` writes, which round-trips every byte but CR, LF and NUL. `test/regression_rfc_conformance_test.gleam` holds the cases found by reading RFC 2046 §5.1 and RFC 7578 against the code.

## Large input

`test/multipartkit/large_input_test.gleam` gives the parsers a header name near the default limit, a body in 20,000 chunks, 50,000 parts and 20,000 parameters. On JavaScript a recursive call that is not a tail call overflows the stack on such input. It also gives `stream.parse` a preamble, headers, a body and padding in 100,000 to 400,000 chunks of one byte, and a parser that reads everything again at each chunk does not finish within the time limit of a test on Erlang. `escape_name`, `new_field` and `new_file` get names of 300,000 bytes or more, `parse_content_disposition` a `filename*` of 500,000 bytes and `allowed_content_types` 200,000 spaces inside a content type. Each test must finish within five seconds, which it measures itself because JavaScript tests have no time limit.

## Nightly runs

`.github/workflows/nightly-property.yml` runs the whole suite ten times with `METAMON_RUNS_MULTIPLIER=10`, each pass with a new seed. A failure report prints its seed and the shrunk input, so the case can be replayed with `metamon.Config(..metamon.default_config(), seed: Some(seed))` and kept as a regression test.

## Coverage

`gleam run -m metamon/mutation -- coverage` (`just coverage`, after `gleam build --target erlang`) runs the tests on the Erlang target with every module under `src/` measured and writes `build/coverage/lcov.info`; `.github/workflows/coverage.yml` reports it with octocov on pull requests and main. On 2026-12-24 it reached about 93% of lines (645 of 695). Most of the others run on JavaScript only, where long input needs loops of its own, and the JavaScript tests run them.

## Mutation testing

`gleam run -m metamon/mutation` changes one operator, `!` or boolean literal in a module under `src/` at a time and runs `gleam test --target erlang` on each change. `.github/workflows/mutation.yml` mutates the modules a pull request or push changes and fails on a survivor that `doc/mutation/baseline.json` does not list; the weekly run mutates every module. `just mutation` runs it locally and `just mutation-record` records a new baseline.

The first run (2026-11-27) scored 84.2% (186 killed, 35 lived). Tests were then added for the first and last lead byte of each UTF-8 range and the lowest and highest continuation byte in a header line that is not UTF-8, every ASCII character in a header name and in an unquoted parameter value, a non-ASCII character in `filename*`, a dash-boundary inside a body line, the carry that `stream.encode` keeps between body chunks, and the header and part limits at exactly the limit for unfinished input and in `stream.parse`, and the score rose to 93.2% (206 killed, 15 lived). On 2026-12-23 the code behind 12 of the 15 survivors was removed: bounds checks that slicing already makes, and the offset after the closing delimiter, which neither parser read. That code scored 98.2% (162 killed, 3 lived). After the stream parser was changed to read each chunk once, it scored 98.4% (188 killed, 3 lived). The baseline is one full local run after the fixes for long names, `filename*` values and content types on JavaScript, on 2026-12-24, and it scored 98.1% (205 killed, 4 lived). Three of the survivors are in `check_line_starts` and its helper `last_newline`, and give the same result:

- Starting the newline search one byte past the end.
- Checking a last line as long as the boundary. It equals the boundary and was rejected already, or it is no prefix of it.
- Searching below the lowest offset, where a line is longer than the boundary.

The fourth sends an input of exactly 256 bytes to the loops that JavaScript needs for a long one. The result is the same there, and Erlang never runs that line.

<!-- mutation:start -->
| Module | Killed | Lived | Timed out | Score |
|---|---:|---:|---:|---:|
| `multipartkit` | 29 | 0 | 0 | 100.0% |
| `multipartkit/internal/bytes` | 10 | 1 | 0 | 90.9% |
| `multipartkit/internal/disposition` | 18 | 0 | 0 | 100.0% |
| `multipartkit/internal/headers` | 37 | 0 | 0 | 100.0% |
| `multipartkit/internal/scan` | 28 | 3 | 0 | 90.3% |
| `multipartkit/internal/text` | 55 | 0 | 0 | 100.0% |
| `multipartkit/stream` | 28 | 0 | 0 | 100.0% |
| all | 205 | 4 | 0 | 98.1% |
<!-- mutation:end -->
