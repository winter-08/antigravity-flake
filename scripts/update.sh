base_url="https://storage.googleapis.com/antigravity-public/antigravity-cli"

fetch() {
  local step=$1 url=$2 response rc status
  shift 2
  fetch_http=
  fetch_rc=0
  if response=$(curl --fail --silent --show-error --location \
    --write-out '\n%{http_code}' "$@" "$url"); then
    printf '%s' "${response%$'\n'*}"
  else
    rc=$?
    fetch_rc=$rc
    status=${response##*$'\n'}
    fetch_http=$status
    if [[ $status =~ ^[1-9][0-9]{2}$ ]]; then
      printf 'Failed to fetch %s (HTTP %s; curl exit %s)\n' "$step" "$status" "$rc" >&2
    else
      printf 'Failed to fetch %s (no HTTP response; curl exit %s)\n' "$step" "$rc" >&2
    fi
    return "$rc"
  fi
}

marker=$(fetch "GCS latest marker" "$base_url/latest") || exit $?
version=$(tr -d '[:space:]' <<<"$marker")
if [[ -z $version ]]; then
  echo "Failed to determine latest Antigravity CLI version" >&2
  exit 1
fi

pinned=
if [[ -f sources.json ]]; then
  pinned=$(jq --exit-status --raw-output '.version' sources.json)
fi
if [[ $pinned == "$version" ]]; then
  echo "Already at Antigravity CLI $version"
  exit 0
fi

stable_version() {
  [[ $1 =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]
}

version_lt() {
  jq --exit-status --null-input --arg a "$1" --arg b "$2" \
    'def parts: split(".") | map(tonumber); ($a | parts) < ($b | parts)' >/dev/null
}

github_releases="https://api.github.com/repos/google-antigravity/antigravity-cli/releases"
auth=()
if [[ -n ${GITHUB_TOKEN:-} ]]; then
  auth=(--header "Authorization: Bearer $GITHUB_TOKEN")
fi

# Require a published mirror. If the marker is ahead of GitHub, try the
# latest stable mirror release instead, but never downgrade the current pin.
if fetch "GitHub release tag for $version" "$github_releases/tags/$version" "${auth[@]}" >/dev/null; then
  :
elif [[ $fetch_http == 404 ]]; then
  release=$(fetch "latest stable GitHub release" "$github_releases/latest" "${auth[@]}") || exit $?
  fallback=$(jq --exit-status --raw-output \
    'select(.draft == false and .prerelease == false) | .tag_name | strings' <<<"$release")
  if ! stable_version "$version" || ! stable_version "$fallback" || ! version_lt "$fallback" "$version"; then
    printf 'Cannot select a stable mirror older than GCS version %s (GitHub tag: %s)\n' "$version" "$fallback" >&2
    exit 1
  fi
  if [[ -n $pinned ]]; then
    if ! stable_version "$pinned"; then
      printf 'Cannot compare the current pin %s to fallback %s\n' "$pinned" "$fallback" >&2
      exit 1
    fi
    if ! version_lt "$pinned" "$fallback"; then
      printf 'Keeping Antigravity CLI %s; GitHub only mirrors %s and the GCS marker is %s\n' "$pinned" "$fallback" "$version"
      exit 0
    fi
  fi
  printf 'GitHub has not mirrored %s; using %s from both sources\n' "$version" "$fallback"
  version=$fallback
else
  exit "$fetch_rc"
fi

manifest=$(fetch "GCS manifest for $version" "$base_url/$version/manifest.json") || exit $?

whole_version=$(jq --exit-status --raw-output '.platforms."linux-x64".url | split("/")[5]' <<<"$manifest")
build_id=${whole_version#"$version"-}

to_sri() {
  local key=$1
  local hex
  hex=$(jq --exit-status --raw-output --arg key "$key" '.platforms[$key].sha512' <<<"$manifest")
  nix --extra-experimental-features nix-command hash convert --hash-algo sha512 --to sri "$hex"
}

url_for() {
  local key=$1
  jq --exit-status --raw-output --arg key "$key" '.platforms[$key].url' <<<"$manifest"
}

jq --null-input \
  --arg version "$version" \
  --arg buildId "$build_id" \
  --arg linux_x64_url "$(url_for linux-x64)" \
  --arg linux_x64_hash "$(to_sri linux-x64)" \
  --arg linux_x64_musl_url "$(url_for linux-x64-musl)" \
  --arg linux_x64_musl_hash "$(to_sri linux-x64-musl)" \
  --arg linux_arm_url "$(url_for linux-arm)" \
  --arg linux_arm_hash "$(to_sri linux-arm)" \
  --arg linux_arm_musl_url "$(url_for linux-arm-musl)" \
  --arg linux_arm_musl_hash "$(to_sri linux-arm-musl)" \
  --arg darwin_x64_url "$(url_for darwin-x64)" \
  --arg darwin_x64_hash "$(to_sri darwin-x64)" \
  --arg darwin_arm_url "$(url_for darwin-arm)" \
  --arg darwin_arm_hash "$(to_sri darwin-arm)" \
  '{
    version: $version,
    buildId: $buildId,
    platforms: {
      "x86_64-linux": {
        glibc: {
          gcsUrl: $linux_x64_url,
          githubAsset: "agy_cli_linux_x64.tar.gz",
          hash: $linux_x64_hash
        },
        musl: {
          gcsUrl: $linux_x64_musl_url,
          githubAsset: "agy_cli_linux_x64_musl.tar.gz",
          hash: $linux_x64_musl_hash
        }
      },
      "aarch64-linux": {
        glibc: {
          gcsUrl: $linux_arm_url,
          githubAsset: "agy_cli_linux_arm64.tar.gz",
          hash: $linux_arm_hash
        },
        musl: {
          gcsUrl: $linux_arm_musl_url,
          githubAsset: "agy_cli_linux_arm64_musl.tar.gz",
          hash: $linux_arm_musl_hash
        }
      },
      "x86_64-darwin": {
        darwin: {
          gcsUrl: $darwin_x64_url,
          githubAsset: "agy_cli_mac_x64.tar.gz",
          hash: $darwin_x64_hash
        }
      },
      "aarch64-darwin": {
        darwin: {
          gcsUrl: $darwin_arm_url,
          githubAsset: "agy_cli_mac_arm64.tar.gz",
          hash: $darwin_arm_hash
        }
      }
    }
  }' >sources.json

echo "Pinned Antigravity CLI $version ($build_id)"
