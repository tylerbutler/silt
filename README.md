# silt

A **git-object** library for Gleam: content-addressed **blob / tree / commit**
objects with **git-canonical SHA-1** ids, plus the JSON/URL response shapes that
expose those objects as a **git-compatible content-addressable storage REST
API**.

`silt` is **pure logic over content** — it owns no persistence. Your stack keeps
its own store and calls `silt` for hashing, serialization, and response shaping.
Where a response must walk child objects (recursive trees, commit history) the
caller supplies a `fetch` function that closes over its own store.

Pure Gleam (`gleam_stdlib`, `gleam_json`, `gleam_crypto`) — no FFI. Uses
`gleam_crypto` for SHA-1. Runs on **both Gleam targets**: object ids are
byte-identical on Erlang and JavaScript.

## Development

Install [mise](https://mise.jdx.dev/), then install the pinned toolchain and run
the common tasks:

```sh
mise install
mise exec -- just ci
```

With mise activated in your shell, the `mise exec --` prefix is optional.
`mise.toml` pins Gleam, Erlang, Node.js, just, and the native
[Trellis](https://github.com/tylerbutler/trellis) CLI (1.8.0). Trellis discovers
the root Gleam package automatically. `gleam.toml` explicitly sets Trellis's
publishing lifecycle to `git_only`: silt is consumed as a pinned git dependency,
not published to Hex. Changelog, version, git tag, and release behavior remains
enabled.

| Task | Purpose |
|------|---------|
| `just build` | Compile for Erlang and JavaScript |
| `just test` | Run Unitest on Erlang and JavaScript (Node.js) |
| `just format` | Format Gleam source |
| `just format-check` | Check formatting without rewriting files |
| `just check` / `just lint` | Type-check both targets |
| `just docs` | Generate Gleam API documentation |
| `just ci` | Run format-check, check, test, and build without auto-formatting |
| `just clean` | Remove Gleam build artifacts |

The existing short aliases (`b`, `t`, `f`, `l`, `c`) and `pr` alias for `ci`
remain available. The Astro site in `website/` is separate from the Gleam
package and retains its own pnpm scripts.

## Modules

| Module | Contents |
|--------|----------|
| `silt/object` | Git object model: `Commit` / `TreeEntry` / `Person`, `object_id` (SHA-1), and the `decode_*` body decoders |
| `silt/rest` | REST response shapes exposing objects as content-addressable storage: `object_response`, `commit_history_response`, `ref_response` |
| `silt` | Convenience re-exports of the most-used API |

## Example

```gleam
import silt
import silt/rest

// Content-addressed id for a blob body (git-canonical SHA-1).
let assert Ok(sha) =
  silt.object_id("blobs", "{\"content\":\"hello\",\"encoding\":\"utf-8\"}")

// Shape a stored object as a REST response. `fetch` resolves child objects
// from the caller's own store (only used by recursive trees / history). It
// tells a missing object (`rest.Missing`) from a store that cannot answer
// (`rest.Unavailable`), so an outage is an error, never a partial tree.
let fetch = fn(sha) {
  case my_store.get(tenant, sha) {
    Ok(body) -> Ok(body)
    Error(NotFound) -> Error(rest.Missing)
    Error(_) -> Error(rest.Unavailable)
  }
}
let response =
  silt.object_response(base_url, tenant, "trees", sha, body, True, fetch)
// -> Error(rest.InvalidObject) for a missing child,
//    Error(rest.StoreUnavailable) for an outage
```
