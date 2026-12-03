# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

silt is a pure-Gleam library of Fluid Framework git-object primitives — content-addressed blob/tree/commit objects with git-canonical SHA-1 ids, plus the REST response shapes that expose those objects as git-compatible content-addressable storage. Source in `src/silt/`, tests in `test/`. Consumed as a git-commit dependency (pinned `ref` in `gleam.toml`); **not published to Hex**.

## Design invariants

- **Byte-exact object ids.** Object ids depend on the exact serialization bytes. Blobs use git-canonical framing (`"blob " <len> \0 <content>`) so ids match real git; trees and commits hash their serialized body directly (the direct-body scheme). Do **not** change framing, header text, or hashing without recomputing every downstream id — a silent change breaks conformance.
- **No persistence.** `silt` is pure logic over content; it owns no store. Anything that must walk child objects (recursive trees, commit history) takes a caller-supplied `fetch: fn(sha) -> Result(body, FetchError)`. Keep it that way (Levee ADR-005 / ADR-006).
- **Walks never return partial results.** A missing or undecodable child is `InvalidObject`; a `fetch` that returns `Unavailable` is `StoreUnavailable`. Do not turn either into a leaf entry or a short history.

## Layout

| Module | Contents |
|--------|----------|
| `silt/object` | Git object model + `object_id` (SHA-1) + `decode_*` body decoders |
| `silt/rest` | REST content-addressable storage response shapes (`object_response`, `commit_history_response`, `ref_response`) |
| `silt` | Convenience re-exports |

## Commands

```bash
mise install                 # install the pinned toolchain, including Trellis
mise exec -- just test       # Unitest suite on Erlang and JavaScript
mise exec -- just check      # type-check both targets (lint is an alias)
mise exec -- just format     # format
mise exec -- just format-check # check formatting without writing
mise exec -- just docs       # generate Gleam API documentation
mise exec -- just ci         # format-check, check, test, build
```

The justfile delegates Gleam tasks directly to Trellis. The root package is
auto-discovered; `gleam.toml` explicitly sets
`tools.trellis.publish.lifecycle.default = "git_only"` to retain changelog,
version, git tag, and release support without Hex publishing.

## Testing

Uses **Unitest** (`unitest`) with native Gleam `let assert` statements. The test
entry point calls `unitest.main()`; `just test` runs the suite on both Erlang
and JavaScript (Node.js).
