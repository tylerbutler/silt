import gleam/dict
import gleam/json
import gleam/list
import gleam/result
import gleam/string
import silt
import silt/object.{Commit, Person, TreeEntry}
import silt/rest
import unitest

pub fn main() -> Nil {
  unitest.main()
}

/// A `fetch` backed by an in-memory dict, for exercising the recursive
/// REST response shapes without a real store.
fn dict_fetch(objects: dict.Dict(String, String)) -> rest.Fetch {
  fn(sha) {
    case dict.get(objects, sha) {
      Ok(body) -> Ok(body)
      Error(_) -> Error(rest.Missing)
    }
  }
}

/// A `fetch` whose store cannot answer.
fn unavailable_fetch(_sha: String) -> Result(String, rest.FetchError) {
  Error(rest.Unavailable)
}

// ─────────────────────────────────────────────────────────────────────────────
// Object ids (git-canonical SHA-1)
// ─────────────────────────────────────────────────────────────────────────────

pub fn blob_object_id_matches_git_test() {
  // `printf 'blob 5\0hello' | sha1sum` — real git object id.
  let assert True =
    silt.object_id("blobs", "{\"content\":\"hello\",\"encoding\":\"utf-8\"}")
    == Ok("b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0")
}

pub fn blob_id_from_bytes_matches_git_test() {
  // Same real git object id, computed straight from the content bytes.
  let assert True =
    object.blob_id(<<"hello">>) == "b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0"
}

pub fn blob_object_id_base64_matches_utf8_test() {
  // "hello" base64-encoded frames to the same bytes, so the same id.
  let assert True =
    silt.object_id(
      "blobs",
      "{\"content\":\"aGVsbG8=\",\"encoding\":\"base64\"}",
    )
    == Ok("b6fc4c620b67d95f953a5c1c1230aaab5db5a1b0")
}

pub fn tree_object_id_is_deterministic_test() {
  let body = "{\"tree\":[]}"
  let id = silt.object_id("trees", body)
  let assert True = result.is_ok(id)
  let assert True = silt.object_id("trees", body) == id
}

pub fn object_id_rejects_unknown_kind_test() {
  let assert True = silt.object_id("tags", "{}") == Error(Nil)
}

// ─────────────────────────────────────────────────────────────────────────────
// Decoders
// ─────────────────────────────────────────────────────────────────────────────

pub fn decode_blob_test() {
  let assert True =
    object.decode_blob("{\"content\":\"hi\",\"encoding\":\"utf-8\"}")
    == Ok(#("hi", "utf-8"))
}

pub fn decode_blob_defaults_encoding_test() {
  let assert True =
    object.decode_blob("{\"content\":\"hi\"}") == Ok(#("hi", "utf-8"))
}

pub fn decode_tree_test() {
  let assert True =
    object.decode_tree(
      "{\"tree\":[{\"path\":\"a.txt\",\"type\":\"blob\",\"sha\":\"s1\"}]}",
    )
    == Ok([TreeEntry("a.txt", "100644", "blob", 0, "s1")])
}

pub fn decode_commit_defaults_committer_to_author_test() {
  let body =
    "{\"tree\":\"t1\",\"author\":{\"name\":\"Ada\",\"email\":\"a@x\",\"date\":\"now\"}}"
  let assert True =
    object.decode_commit(body)
    == Ok(Commit(
      "t1",
      [],
      "",
      Person("Ada", "a@x", "now"),
      Person("Ada", "a@x", "now"),
    ))
}

/// The Historian `ICreateCommitParams` types `date` as a string, but real
/// callers send Unix seconds — levee's GitController passes the field through
/// untouched, so a numeric date round-trips there. Accept either and normalise
/// to a string rather than rejecting a commit that could have been stored.
pub fn decode_commit_accepts_numeric_author_date_test() {
  let body =
    "{\"tree\":\"t1\",\"author\":{\"name\":\"Ada\",\"email\":\"a@x\",\"date\":1767225600}}"
  let assert True =
    object.decode_commit(body)
    == Ok(Commit(
      "t1",
      [],
      "",
      Person("Ada", "a@x", "1767225600"),
      Person("Ada", "a@x", "1767225600"),
    ))
}

pub fn decode_ref_test() {
  let assert True =
    silt.decode_ref("{\"ref\":\"refs/heads/main\",\"sha\":\"abc\"}")
    == Ok(#("refs/heads/main", "abc"))
}

// ─────────────────────────────────────────────────────────────────────────────
// REST response shapes
// ─────────────────────────────────────────────────────────────────────────────

pub fn normalize_ref_qualifies_bare_refs_test() {
  let assert True = rest.normalize_ref("heads/main") == "refs/heads/main"
  let assert True = rest.normalize_ref("refs/heads/main") == "refs/heads/main"
}

pub fn ref_response_shape_test() {
  let response = silt.ref_response("http://h", "t", "heads/main", "abc")
  let assert True =
    json.to_string(response)
    == "{\"ref\":\"refs/heads/main\","
    <> "\"url\":\"http://h/repos/t/git/refs/heads/main\","
    <> "\"object\":{\"type\":\"commit\",\"sha\":\"abc\","
    <> "\"url\":\"http://h/repos/t/git/commits/abc\"}}"
}

pub fn blob_object_response_shape_test() {
  let response =
    silt.object_response(
      "http://h",
      "t",
      "blobs",
      "s1",
      "{\"content\":\"hi\",\"encoding\":\"utf-8\"}",
      False,
      dict_fetch(dict.new()),
    )
  case response {
    Ok(body) -> {
      let assert True =
        json.to_string(body)
        == "{\"sha\":\"s1\",\"size\":2,\"content\":\"hi\","
        <> "\"encoding\":\"utf-8\",\"url\":\"http://h/repos/t/git/blobs/s1\"}"
    }
    Error(_) -> panic as "expected Ok blob response"
  }
}

pub fn recursive_tree_response_flattens_children_test() {
  let child =
    "{\"tree\":[{\"path\":\"b.txt\",\"type\":\"blob\",\"sha\":\"bsha\"}]}"
  let root =
    "{\"tree\":["
    <> "{\"path\":\"dir\",\"type\":\"tree\",\"sha\":\"child\"},"
    <> "{\"path\":\"a.txt\",\"type\":\"blob\",\"sha\":\"asha\"}]}"
  let fetch = dict_fetch(dict.from_list([#("child", child)]))
  let response =
    silt.object_response("http://h", "t", "trees", "root", root, True, fetch)
  case response {
    // The nested entry is emitted with a prefixed path.
    Ok(body) -> {
      let assert True =
        string.contains(json.to_string(body), "\"path\":\"dir/b.txt\"")
    }
    Error(_) -> panic as "expected Ok tree response"
  }
}

pub fn recursive_tree_response_rejects_a_missing_or_invalid_child_test() {
  let root =
    "{\"tree\":[{\"path\":\"dir\",\"type\":\"tree\",\"sha\":\"child\"}]}"
  // A missing child and a child that is not a tree both make the snapshot
  // invalid; neither may be emitted as a leaf.
  [dict.new(), dict.from_list([#("child", "not a tree")])]
  |> list.each(fn(objects) {
    let response =
      silt.object_response(
        "http://h",
        "t",
        "trees",
        "root",
        root,
        True,
        dict_fetch(objects),
      )
    let assert True =
      result.map(response, json.to_string) == Error(rest.InvalidObject)
  })
}

pub fn recursive_tree_response_reports_an_unavailable_store_test() {
  let root =
    "{\"tree\":[{\"path\":\"dir\",\"type\":\"tree\",\"sha\":\"child\"}]}"
  let response =
    silt.object_response(
      "http://h",
      "t",
      "trees",
      "root",
      root,
      True,
      unavailable_fetch,
    )
  let assert True =
    result.map(response, json.to_string) == Error(rest.StoreUnavailable)
}

pub fn flat_tree_response_does_not_fetch_test() {
  let root =
    "{\"tree\":[{\"path\":\"dir\",\"type\":\"tree\",\"sha\":\"child\"}]}"
  let response =
    silt.object_response(
      "http://h",
      "t",
      "trees",
      "root",
      root,
      False,
      unavailable_fetch,
    )
  let assert True = result.is_ok(response)
}

pub fn commit_history_walks_parents_test() {
  let c1 = "{\"tree\":\"t1\",\"author\":{\"name\":\"Ada\"}}"
  let c2 =
    "{\"tree\":\"t2\",\"parents\":[\"c1\"],\"author\":{\"name\":\"Ada\"}}"
  let fetch = dict_fetch(dict.from_list([#("c1", c1), #("c2", c2)]))
  let response = rest.commit_history_response("http://h", "t", "c2", 10, fetch)
  let assert True = result.map(response, list.length) == Ok(2)
}

pub fn commit_history_respects_count_test() {
  let c1 = "{\"tree\":\"t1\",\"author\":{\"name\":\"Ada\"}}"
  let c2 =
    "{\"tree\":\"t2\",\"parents\":[\"c1\"],\"author\":{\"name\":\"Ada\"}}"
  let fetch = dict_fetch(dict.from_list([#("c1", c1), #("c2", c2)]))
  let response = rest.commit_history_response("http://h", "t", "c2", 1, fetch)
  let assert True = result.map(response, list.length) == Ok(1)
}

pub fn commit_history_rejects_a_missing_or_invalid_parent_test() {
  let c2 =
    "{\"tree\":\"t2\",\"parents\":[\"c1\"],\"author\":{\"name\":\"Ada\"}}"
  // A short history would look like a root; a broken chain is an error.
  [
    dict.from_list([#("c2", c2)]),
    dict.from_list([#("c1", "not a commit"), #("c2", c2)]),
  ]
  |> list.each(fn(objects) {
    let response =
      rest.commit_history_response(
        "http://h",
        "t",
        "c2",
        10,
        dict_fetch(objects),
      )
    let assert True =
      result.map(response, list.length) == Error(rest.InvalidObject)
  })
}

pub fn commit_history_reports_an_unavailable_store_test() {
  let response =
    rest.commit_history_response("http://h", "t", "c2", 10, unavailable_fetch)
  let assert True =
    result.map(response, list.length) == Error(rest.StoreUnavailable)
}

pub fn object_response_rejects_an_unknown_kind_test() {
  let response =
    silt.object_response(
      "http://h",
      "t",
      "tags",
      "s1",
      "{}",
      False,
      dict_fetch(dict.new()),
    )
  let assert True =
    result.map(response, json.to_string) == Error(rest.InvalidObject)
}
