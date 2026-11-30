manifest_base="https://antigravity-hub-auto-updater-974169037036.us-central1.run.app/manifest"
sources_file="pkgs/antigravity-hub/sources.json"

fetch_manifest() {
  local name=$1
  curl --fail --silent --show-error --location "$manifest_base/$name.yml"
}

extract_asset() {
  local manifest=$1
  local ext=$2
  local json version url sha512 whole_version build_id

  json=$(yq --output-format=json <<<"$manifest")
  version=$(jq --exit-status --raw-output '.version' <<<"$json")
  url=$(jq --exit-status --raw-output --arg ext "$ext" 'first(.files[] | select(.url | endswith($ext)) | .url)' <<<"$json")
  sha512=$(jq --exit-status --raw-output --arg ext "$ext" 'first(.files[] | select(.url | endswith($ext)) | .sha512)' <<<"$json")
  whole_version=$(jq --exit-status --raw-output 'split("/")[5]' <<<"\"$url\"")
  build_id=${whole_version#"$version"-}

  if [[ -z $version || -z $build_id || -z $url || -z $sha512 ]]; then
    echo "Failed to parse Antigravity Hub manifest for $ext" >&2
    exit 1
  fi

  printf '%s\t%s\t%s\tsha512-%s\n' "$version" "$build_id" "$url" "$sha512"
}

linux_x64_row=$(extract_asset "$(fetch_manifest latest-x64-linux)" ".deb")
IFS=$'\t' read -r linux_x64_ver linux_x64_bid linux_x64_url linux_x64_hash <<<"$linux_x64_row"

linux_arm_row=$(extract_asset "$(fetch_manifest latest-arm64-linux-arm64)" ".deb")
IFS=$'\t' read -r linux_arm_ver linux_arm_bid linux_arm_url linux_arm_hash <<<"$linux_arm_row"

darwin_x64_row=$(extract_asset "$(fetch_manifest latest-x64-mac)" ".zip")
IFS=$'\t' read -r darwin_x64_ver darwin_x64_bid darwin_x64_url darwin_x64_hash <<<"$darwin_x64_row"

darwin_arm_row=$(extract_asset "$(fetch_manifest latest-arm64-mac)" ".zip")
IFS=$'\t' read -r darwin_arm_ver darwin_arm_bid darwin_arm_url darwin_arm_hash <<<"$darwin_arm_row"

expected="$linux_x64_ver-$linux_x64_bid"
for pair in \
  "aarch64-linux:$linux_arm_ver-$linux_arm_bid" \
  "x86_64-darwin:$darwin_x64_ver-$darwin_x64_bid" \
  "aarch64-darwin:$darwin_arm_ver-$darwin_arm_bid"; do
  platform=${pair%%:*}
  actual=${pair#*:}
  if [[ $actual != "$expected" ]]; then
    echo "Antigravity Hub release mismatch: x86_64-linux is $expected, $platform is $actual; skipping update" >&2
    exit 1
  fi
done

version=$linux_x64_ver
build_id=$linux_x64_bid

if [[ -f $sources_file ]] \
  && [[ $(jq --raw-output .version "$sources_file") == "$version" ]] \
  && [[ $(jq --raw-output .buildId "$sources_file") == "$build_id" ]]; then
  echo "Already at Antigravity Hub $version ($build_id)"
  exit 0
fi

jq --null-input \
  --arg version "$version" \
  --arg buildId "$build_id" \
  --arg linux_x64_url "$linux_x64_url" \
  --arg linux_x64_hash "$linux_x64_hash" \
  --arg linux_arm_url "$linux_arm_url" \
  --arg linux_arm_hash "$linux_arm_hash" \
  --arg darwin_x64_url "$darwin_x64_url" \
  --arg darwin_x64_hash "$darwin_x64_hash" \
  --arg darwin_arm_url "$darwin_arm_url" \
  --arg darwin_arm_hash "$darwin_arm_hash" \
  '{
    version: $version,
    buildId: $buildId,
    platforms: {
      "x86_64-linux": {
        url: $linux_x64_url,
        hash: $linux_x64_hash
      },
      "aarch64-linux": {
        url: $linux_arm_url,
        hash: $linux_arm_hash
      },
      "x86_64-darwin": {
        url: $darwin_x64_url,
        hash: $darwin_x64_hash
      },
      "aarch64-darwin": {
        url: $darwin_arm_url,
        hash: $darwin_arm_hash
      }
    }
  }' >"$sources_file"

echo "Pinned Antigravity Hub $version ($build_id)"
