//// REST response shapes that expose git objects as git-compatible
//// content-addressable storage: the JSON and URL builders for blob, tree,
//// commit, ref, and commit-history responses.
////
//// Like `silt/object`, this module owns no persistence. Where a response must
//// walk child objects (recursive trees, commit history) the caller supplies a
//// `fetch` function — `fn(sha) -> Result(String, FetchError)` — closing over
//// its own store and tenant.

import gleam/bit_array
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import silt/object.{type Commit, type Person, type TreeEntry, TreeEntry}

/// Resolve an object body by SHA. Supplied by the caller so response shaping
/// stays backend-agnostic.
pub type Fetch =
  fn(String) -> Result(String, FetchError)

/// Why a `Fetch` returned no body. The difference matters: a missing object
/// makes a response invalid, but an unavailable store says nothing about the
/// object.
pub type FetchError {
  /// The store has no object with this SHA.
  Missing
  /// The store could not answer. The object can still exist.
  Unavailable
}

/// Why a response could not be built. A walk never returns part of a tree or
/// history: it returns one of these instead.
pub type ResponseError {
  /// The object, or an object it names, is missing, does not decode, or is
  /// of an unknown kind.
  InvalidObject
  /// `fetch` returned `Unavailable`.
  StoreUnavailable
}

/// Build the REST response for a stored object of `kind`
/// (`"blobs"` | `"trees"` | `"commits"`). Recursive trees use `fetch` to walk
/// children.
pub fn object_response(
  base_url: String,
  tenant: String,
  kind: String,
  sha: String,
  body: String,
  recursive: Bool,
  fetch: Fetch,
) -> Result(json.Json, ResponseError) {
  case kind {
    "blobs" -> blob_response(base_url, tenant, sha, body)
    "trees" -> tree_response(base_url, tenant, sha, body, recursive, fetch)
    "commits" -> commit_response(base_url, tenant, sha, body)
    _ -> Error(InvalidObject)
  }
}

/// Build the detailed commit response for a single commit body.
pub fn commit_details_response(
  base_url: String,
  tenant: String,
  sha: String,
  body: String,
) -> Result(json.Json, Nil) {
  case object.decode_commit(body) {
    Ok(commit) -> Ok(commit_details_json(base_url, tenant, sha, commit))
    Error(_) -> Error(Nil)
  }
}

/// Build the commit-history response, walking first parents up to `count`
/// commits via `fetch`. The walk stops at a root commit; a missing or invalid
/// commit before that is an error, not the end of the history.
pub fn commit_history_response(
  base_url: String,
  tenant: String,
  sha: String,
  count: Int,
  fetch: Fetch,
) -> Result(List(json.Json), ResponseError) {
  collect_commit_history(base_url, tenant, sha, count, fetch)
}

/// Build a ref response for `ref` pointing at commit `sha`.
pub fn ref_response(
  base_url: String,
  tenant: String,
  ref: String,
  sha: String,
) -> json.Json {
  let ref = normalize_ref(ref)
  json.object([
    #("ref", json.string(ref)),
    #(
      "url",
      json.string(
        base_url
        <> "/repos/"
        <> tenant
        <> "/git/refs/"
        <> string.drop_start(ref, 5),
      ),
    ),
    #(
      "object",
      json.object([
        #("type", json.string("commit")),
        #("sha", json.string(sha)),
        #("url", json.string(object_url(base_url, tenant, "commits", sha))),
      ]),
    ),
  ])
}

/// Normalize a ref to its fully-qualified `refs/...` form.
pub fn normalize_ref(ref: String) -> String {
  case string.starts_with(ref, "refs/") {
    True -> ref
    False -> "refs/" <> ref
  }
}

fn blob_response(
  base_url: String,
  tenant: String,
  sha: String,
  body: String,
) -> Result(json.Json, ResponseError) {
  case object.decode_blob(body) {
    Error(_) -> Error(InvalidObject)
    Ok(#(content, encoding)) ->
      case object.blob_content(content, encoding) {
        Error(_) -> Error(InvalidObject)
        Ok(bytes) ->
          Ok(
            json.object([
              #("sha", json.string(sha)),
              #("size", json.int(bit_array.byte_size(bytes))),
              #("content", json.string(content)),
              #("encoding", json.string(encoding)),
              #("url", json.string(object_url(base_url, tenant, "blobs", sha))),
            ]),
          )
      }
  }
}

fn tree_response(
  base_url: String,
  tenant: String,
  sha: String,
  body: String,
  recursive: Bool,
  fetch: Fetch,
) -> Result(json.Json, ResponseError) {
  case object.decode_tree(body) {
    Error(_) -> Error(InvalidObject)
    Ok(entries) -> {
      use entries <- result.try(case recursive {
        True -> flatten_tree(fetch, "", entries, 64)
        False -> Ok(entries)
      })
      Ok(
        json.object([
          #("sha", json.string(sha)),
          #("url", json.string(object_url(base_url, tenant, "trees", sha))),
          #(
            "tree",
            json.preprocessed_array(
              list.map(entries, fn(entry) {
                json.object([
                  #("path", json.string(entry.path)),
                  #("mode", json.string(entry.mode)),
                  #("type", json.string(entry.kind)),
                  #("size", json.int(entry.size)),
                  #("sha", json.string(entry.sha)),
                  #(
                    "url",
                    json.string(object_url(
                      base_url,
                      tenant,
                      entry.kind <> "s",
                      entry.sha,
                    )),
                  ),
                ])
              }),
            ),
          ),
        ]),
      )
    }
  }
}

fn flatten_tree(
  fetch: Fetch,
  prefix: String,
  entries: List(TreeEntry),
  depth: Int,
) -> Result(List(TreeEntry), ResponseError) {
  list.try_map(entries, fn(entry) {
    let path = case prefix {
      "" -> entry.path
      _ -> prefix <> "/" <> entry.path
    }
    let current = TreeEntry(..entry, path: path)
    case entry.kind, depth > 0 {
      "tree", True -> {
        use body <- result.try(fetch(entry.sha) |> result.map_error(walk_error))
        use children <- result.try(
          object.decode_tree(body) |> result.replace_error(InvalidObject),
        )
        use nested <- result.try(flatten_tree(fetch, path, children, depth - 1))
        Ok([current, ..nested])
      }
      _, _ -> Ok([current])
    }
  })
  |> result.map(list.flatten)
}

fn walk_error(error: FetchError) -> ResponseError {
  case error {
    Missing -> InvalidObject
    Unavailable -> StoreUnavailable
  }
}

fn commit_response(
  base_url: String,
  tenant: String,
  sha: String,
  body: String,
) -> Result(json.Json, ResponseError) {
  case object.decode_commit(body) {
    Error(_) -> Error(InvalidObject)
    Ok(commit) ->
      Ok(
        json.object([
          #("sha", json.string(sha)),
          #("url", json.string(object_url(base_url, tenant, "commits", sha))),
          #("author", person_json(commit.author)),
          #("committer", person_json(commit.committer)),
          #("message", json.string(commit.message)),
          #("tree", commit_hash_json(base_url, tenant, "trees", commit.tree)),
          #(
            "parents",
            json.preprocessed_array(
              list.map(commit.parents, commit_hash_json(
                base_url,
                tenant,
                "commits",
                _,
              )),
            ),
          ),
        ]),
      )
  }
}

fn collect_commit_history(
  base_url: String,
  tenant: String,
  sha: String,
  remaining: Int,
  fetch: Fetch,
) -> Result(List(json.Json), ResponseError) {
  case remaining > 0 {
    False -> Ok([])
    True -> {
      use body <- result.try(fetch(sha) |> result.map_error(walk_error))
      use commit <- result.try(
        object.decode_commit(body) |> result.replace_error(InvalidObject),
      )
      use older <- result.try(case commit.parents {
        [parent, ..] ->
          collect_commit_history(base_url, tenant, parent, remaining - 1, fetch)
        [] -> Ok([])
      })
      Ok([commit_details_json(base_url, tenant, sha, commit), ..older])
    }
  }
}

fn commit_details_json(
  base_url: String,
  tenant: String,
  sha: String,
  commit: Commit,
) -> json.Json {
  let commit_url = object_url(base_url, tenant, "commits", sha)
  json.object([
    #("sha", json.string(sha)),
    #("url", json.string(commit_url)),
    #(
      "commit",
      json.object([
        #("url", json.string(commit_url)),
        #("author", person_json(commit.author)),
        #("committer", person_json(commit.committer)),
        #("message", json.string(commit.message)),
        #("tree", commit_hash_json(base_url, tenant, "trees", commit.tree)),
      ]),
    ),
    #(
      "parents",
      json.preprocessed_array(
        list.map(commit.parents, commit_hash_json(
          base_url,
          tenant,
          "commits",
          _,
        )),
      ),
    ),
  ])
}

fn person_json(person: Person) -> json.Json {
  json.object([
    #("name", json.string(person.name)),
    #("email", json.string(person.email)),
    #("date", json.string(person.date)),
  ])
}

fn commit_hash_json(
  base_url: String,
  tenant: String,
  kind: String,
  sha: String,
) -> json.Json {
  json.object([
    #("sha", json.string(sha)),
    #("url", json.string(object_url(base_url, tenant, kind, sha))),
  ])
}

fn object_url(
  base_url: String,
  tenant: String,
  kind: String,
  sha: String,
) -> String {
  base_url <> "/repos/" <> tenant <> "/git/" <> kind <> "/" <> sha
}
