//// silt — a shared git-object + Historian library.
////
//// Convenience re-exports of the most-used API. The full surface lives in
//// `silt/object` (the content-addressed git object model + SHA-1 ids) and
//// `silt/rest` (the REST content-addressable storage response shapes).

import gleam/json
import silt/object
import silt/rest

pub type Commit =
  object.Commit

pub type TreeEntry =
  object.TreeEntry

pub type Person =
  object.Person

/// A `fn(sha) -> Result(body, FetchError)` supplied by callers so response
/// shaping stays backend-agnostic.
pub type Fetch =
  rest.Fetch

/// Why a `Fetch` returned no body: `rest.Missing` or `rest.Unavailable`.
pub type FetchError =
  rest.FetchError

/// Why a response could not be built: `rest.InvalidObject` or
/// `rest.StoreUnavailable`.
pub type ResponseError =
  rest.ResponseError

/// Compute the content-addressed id for an object body of the given kind
/// (`"blobs"` | `"trees"` | `"commits"`). Blobs use git-canonical framing.
pub fn object_id(kind: String, body: String) -> Result(String, Nil) {
  object.object_id(kind, body)
}

/// Build the REST response for a stored object. Recursive trees walk
/// children via `fetch`.
pub fn object_response(
  base_url: String,
  tenant: String,
  kind: String,
  sha: String,
  body: String,
  recursive: Bool,
  fetch: Fetch,
) -> Result(json.Json, ResponseError) {
  rest.object_response(base_url, tenant, kind, sha, body, recursive, fetch)
}

/// Build a ref response for `ref` pointing at commit `sha`.
pub fn ref_response(
  base_url: String,
  tenant: String,
  ref: String,
  sha: String,
) -> json.Json {
  rest.ref_response(base_url, tenant, ref, sha)
}

/// Decode a ref-update body into `#(ref, sha)`.
pub fn decode_ref(body: String) -> Result(#(String, String), Nil) {
  object.decode_ref(body)
}
