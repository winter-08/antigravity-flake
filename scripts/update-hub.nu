const MANIFEST_BASE = "https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest"
const SOURCES_FILE = "pkgs/antigravity-hub/sources.json"

const TARGETS = [
  { system: "x86_64-linux", manifest: "latest-x64-linux", ext: ".AppImage" }
  { system: "aarch64-linux", manifest: "latest-arm64-linux-arm64", ext: ".AppImage" }
  { system: "x86_64-darwin", manifest: "latest-x64-mac", ext: ".zip" }
  { system: "aarch64-darwin", manifest: "latest-arm64-mac", ext: ".zip" }
]

def write-result [status: string, pinned: string, upstream: string, notes: string] {
  if ($env.GITHUB_OUTPUT? | is-not-empty) {
    $"status=($status)\npinned=($pinned)\nupstream=($upstream)\nnotes=($notes)\n"
    | save --append $env.GITHUB_OUTPUT
  }

  if ($env.GITHUB_STEP_SUMMARY? | is-not-empty) {
    [
      "### Antigravity Hub"
      ""
      "| Package | Pinned | Upstream | Status | Notes |"
      "| --- | --- | --- | --- | --- |"
      $"| `antigravity-hub` | `($pinned)` | `($upstream)` | **($status)** | ($notes) |"
      ""
    ]
    | str join "\n"
    | $"($in)\n"
    | save --append $env.GITHUB_STEP_SUMMARY
  }
}

def fail [pinned: string, upstream: string, msg: string] {
  print --stderr $"Error: ($msg)"
  write-result "failed" $pinned $upstream $msg
  exit 1
}

def summarize-versions [sources: record] {
  let vals = (
    $sources
    | values
    | where {|v| ($v | describe) | str starts-with "record" }
    | each {|v| $v.version? | default "none" }
    | uniq
  )
  if ($vals | is-empty) {
    "none"
  } else if ($vals | length) == 1 {
    $vals | first
  } else {
    $sources
    | items {|sys, v| $"($sys):($v.version? | default 'none')" }
    | str join ", "
  }
}

def fetch-target [target: record, pinned_summary: string] {
  let url = $"($MANIFEST_BASE)/($target.manifest).yml"
  let resp = try {
    let r = (http get --full --raw --allow-errors $url)
    { ok: true, status: $r.status, body: $r.body, error: "" }
  } catch {|err|
    { ok: false, status: 0, body: "", error: $err.msg }
  }

  if (not $resp.ok) or ($resp.status != 200) {
    fail $pinned_summary "unknown" $"Failed to fetch ($url) \(status=($resp.status) ($resp.error))"
  }

  let parsed = try {
    $resp.body | from yaml
  } catch {|err|
    fail $pinned_summary "unknown" $"Failed to parse YAML from ($url): ($err.msg)"
  }

  let version = ($parsed.version? | default "" | into string)
  let files = ($parsed.files? | default [])
  let matched = ($files | where {|f| ($f.url? | default "") | str ends-with $target.ext })

  if ($version | is-empty) or ($matched | is-empty) {
    let available = ($files | each {|f| $f.url? | default "" } | to json --raw)
    fail $pinned_summary (if ($version | is-empty) { "unknown" } else { $version }) $"Manifest ($target.manifest).yml missing expected '($target.ext)' asset \(version='($version)', files=($available))"
  }

  let asset = ($matched | first)
  let asset_url = ($asset.url? | default "")
  let sha512 = ($asset.sha512? | default "")
  if ($asset_url | is-empty) or ($sha512 | is-empty) {
    fail $pinned_summary $version $"Manifest ($target.manifest).yml matched '($target.ext)' without url/sha512"
  }

  let url_parts = ($asset_url | split row "/")
  let whole_version = ($url_parts.5? | default "")
  let prefix = $"($version)-"
  if not ($whole_version | str starts-with $prefix) {
    fail $pinned_summary $version $"Could not extract buildId from ($target.manifest).yml URL segment '($whole_version)'"
  }
  let build_id = ($whole_version | str replace $prefix "")
  if ($build_id | is-empty) {
    fail $pinned_summary $version $"Empty buildId extracted from ($target.manifest).yml URL segment '($whole_version)'"
  }

  {
    version: $version
    buildId: $build_id
    url: $asset_url
    hash: $"sha512-($sha512)"
  }
}

def main [] {
  let existing = if ($SOURCES_FILE | path exists) {
    let raw = (open $SOURCES_FILE)
    # Handle migration gracefully if an older nested schema is present.
    if ("platforms" in $raw) { {} } else { $raw }
  } else {
    {}
  }

  let pinned_summary = (summarize-versions $existing)

  mut fetched = {}
  for target in $TARGETS {
    let entry = (fetch-target $target $pinned_summary)
    $fetched = ($fetched | upsert $target.system $entry)
  }

  let merged = ($existing | merge $fetched)
  let upstream_summary = (summarize-versions $merged)

  let changed = (
    $TARGETS
    | each {|t|
      let old = if ($t.system in $existing) { $existing | get $t.system } else { null }
      let new = ($merged | get $t.system)
      if $old != $new {
        $"($t.system)->($new.version)"
      } else {
        null
      }
    }
    | compact
  )

  if ($changed | is-empty) {
    let msg = $"Already at Antigravity Hub ($upstream_summary)"
    print $msg
    write-result "up-to-date" $pinned_summary $upstream_summary $msg
    return
  }

  $"($merged | to json --indent 2)\n" | save --force $SOURCES_FILE

  let changed_list = ($changed | str join ", ")
  let notes = $"Updated ($changed_list)"
  print $"Pinned Antigravity Hub ($upstream_summary) \(($changed_list))"
  write-result "updated" $pinned_summary $upstream_summary $notes
}
