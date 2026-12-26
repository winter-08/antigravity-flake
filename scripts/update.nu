def main [] {
  let cli_ok = try {
    ^$nu.current-exe ($env.FILE_PWD | path join "update-cli.nu")
    true
  } catch {
    false
  }

  let hub_ok = try {
    ^$nu.current-exe ($env.FILE_PWD | path join "update-hub.nu")
    true
  } catch {
    false
  }

  if not ($cli_ok and $hub_ok) {
    exit 1
  }
}
