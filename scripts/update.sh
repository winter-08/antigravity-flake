status=0
update-antigravity-cli || status=$?
update-antigravity-hub || status=$?
exit "$status"
