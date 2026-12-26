const BASE_URL = "https://storage.googleapis.com/antigravity-public/antigravity-cli"
const SOURCES_FILE = "pkgs/antigravity-cli/sources.json"

def write-result [status: string, pinned: string, upstream: string, notes: string] {
  if ($env.GITHUB_OUTPUT? | is-not-empty) {
    $"status=($status)\npinned=($pinned)\nupstream=($upstream)\nnotes=($notes)\n"
    | save --append $env.GITHUB_OUTPUT
  }

  if ($env.GITHUB_STEP_SUMMARY? | is-not-empty) {
    [
      "### Antigravity CLI"
      ""
      "| Package | Pinned | Upstream | Status | Notes |"
      "| --- | --- | --- | --- | --- |"
      $"| `antigravity-cli` | `($pinned)` | `($upstream)` | **($status)** | ($notes) |"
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

def http-fetch [url: string, headers: record = {}] {
  try {
    let resp = (http get --full --raw --allow-errors --headers $headers $url)
    { ok: true, status: $resp.status, body: $resp.body, error: "" }
  } catch {|err|
    { ok: false, status: 0, body: "", error: $err.msg }
  }
}

def to-sri [hex: string] {
  $"sha512-($hex | decode hex | encode base64)"
}

def make-entry [platform: record, gh_asset: string, gh_assets: list<string>] {
  let base = {
    gcsUrl: $platform.url
    hash: (to-sri $platform.sha512)
  }
  if ($gh_asset in $gh_assets) {
    $base | insert githubAsset $gh_asset
  } else {
    $base
  }
}

def main [] {
  let pinned_version = if ($SOURCES_FILE | path exists) {
    (open $SOURCES_FILE).version? | default "none"
  } else {
    "none"
  }

  let latest_url = $"($BASE_URL)/latest"
  let latest_resp = (http-fetch $latest_url)
  if (not $latest_resp.ok) or ($latest_resp.status != 200) {
    fail $pinned_version "unknown" $"Failed to fetch ($latest_url) \(status=($latest_resp.status) ($latest_resp.error))"
  }

  let version = ($latest_resp.body | str trim)
  if ($version | is-empty) {
    fail $pinned_version "unknown" $"Empty version returned by ($latest_url)"
  }

  if $pinned_version == $version {
    let msg = $"Already at Antigravity CLI ($version)"
    print $msg
    write-result "up-to-date" $pinned_version $version $msg
    return
  }

  let manifest_url = $"($BASE_URL)/($version)/manifest.json"
  let manifest_resp = (http-fetch $manifest_url)
  if (not $manifest_resp.ok) or ($manifest_resp.status != 200) {
    fail $pinned_version $version $"Failed to fetch ($manifest_url) \(status=($manifest_resp.status) ($manifest_resp.error))"
  }

  let manifest = try {
    $manifest_resp.body | from json
  } catch {|err|
    fail $pinned_version $version $"Invalid JSON from ($manifest_url): ($err.msg)"
  }

  let platforms = ($manifest.platforms? | default {})
  let available_keys = ($platforms | columns | to json --raw)
  for key in ["linux-x64", "linux-arm", "darwin-x64", "darwin-arm"] {
    if not ($key in $platforms) {
      fail $pinned_version $version $"Missing required platform '($key)' in manifest.json; found keys: ($available_keys)"
    }
    let entry = ($platforms | get $key)
    if ($entry.url? | is-empty) or ($entry.sha512? | is-empty) {
      fail $pinned_version $version $"Platform '($key)' missing url or sha512 in manifest.json"
    }
  }

  let url_parts = ($platforms."linux-x64".url | split row "/")
  let whole_version = ($url_parts.5? | default "")
  let prefix = $"($version)-"
  if not ($whole_version | str starts-with $prefix) {
    fail $pinned_version $version $"Could not extract buildId from linux-x64 URL segment '($whole_version)'"
  }
  let build_id = ($whole_version | str replace $prefix "")
  if ($build_id | is-empty) {
    fail $pinned_version $version $"Empty buildId extracted from linux-x64 URL segment '($whole_version)'"
  }

  # Opportunistically check GitHub Releases for byte-identical fallback mirrors.
  let gh_headers = if ($env.GITHUB_TOKEN? | is-not-empty) {
    { Authorization: $"Bearer ($env.GITHUB_TOKEN)" }
  } else {
    {}
  }
  let gh_resp = (http-fetch $"https://api.github.com/repos/google-antigravity/antigravity-cli/releases/tags/($version)" $gh_headers)
  let gh_published = ($gh_resp.ok and $gh_resp.status == 200)
  let gh_assets = if $gh_published {
    try {
      ($gh_resp.body | from json).assets? | default [] | each {|a| $a.name? | default "" }
    } catch {
      []
    }
  } else {
    []
  }

  let has_musl = (
    ("linux-x64-musl" in $platforms)
    and ("linux-arm-musl" in $platforms)
    and ($platforms."linux-x64-musl".url? | is-not-empty)
    and ($platforms."linux-x64-musl".sha512? | is-not-empty)
    and ($platforms."linux-arm-musl".url? | is-not-empty)
    and ($platforms."linux-arm-musl".sha512? | is-not-empty)
  )

  let linux_x64 = if $has_musl {
    {
      glibc: (make-entry $platforms."linux-x64" "agy_cli_linux_x64.tar.gz" $gh_assets)
      musl: (make-entry $platforms."linux-x64-musl" "agy_cli_linux_x64_musl.tar.gz" $gh_assets)
    }
  } else {
    {
      glibc: (make-entry $platforms."linux-x64" "agy_cli_linux_x64.tar.gz" $gh_assets)
    }
  }

  let linux_arm = if $has_musl {
    {
      glibc: (make-entry $platforms."linux-arm" "agy_cli_linux_arm64.tar.gz" $gh_assets)
      musl: (make-entry $platforms."linux-arm-musl" "agy_cli_linux_arm64_musl.tar.gz" $gh_assets)
    }
  } else {
    {
      glibc: (make-entry $platforms."linux-arm" "agy_cli_linux_arm64.tar.gz" $gh_assets)
    }
  }

  let output = {
    version: $version
    buildId: $build_id
    platforms: {
      "x86_64-linux": $linux_x64
      "aarch64-linux": $linux_arm
      "x86_64-darwin": {
        darwin: (make-entry $platforms."darwin-x64" "agy_cli_mac_x64.tar.gz" $gh_assets)
      }
      "aarch64-darwin": {
        darwin: (make-entry $platforms."darwin-arm" "agy_cli_mac_arm64.tar.gz" $gh_assets)
      }
    }
  }

  $"($output | to json --indent 2)\n" | save --force $SOURCES_FILE

  let musl_note = if $has_musl { "includes musl builds" } else { "no musl builds in manifest" }
  let gh_note = if $gh_published { "GitHub mirror verified" } else { "GitHub mirror not yet published" }
  let notes = $"Pinned ($version) \(($build_id); ($musl_note); ($gh_note))"
  print $"Pinned Antigravity CLI ($version) \(($build_id); ($musl_note); ($gh_note))"
  write-result "updated" $pinned_version $version $notes
}
