# Shared signing helper, sourced by run-app.sh and package.sh so dev and
# packaged builds always use the SAME identity (drift silently resets users'
# TCC grants on upgrade).
#
# sign_app <path-to-app>: signs with the local "NotchIsland Dev" cert when
# present (stable TCC identity across rebuilds), falling back to ad-hoc —
# including when identity signing FAILS (denied key ACL, untrusted cert) —
# so the build never silently aborts.
sign_app() {
  local app="$1"
  local identity
  identity=$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -m1 'NotchIsland Dev' | awk '{print $2}')
  if [ -n "$identity" ] && codesign -f -s "$identity" "$app"; then
    return 0
  fi
  if [ -n "$identity" ]; then
    echo "warning: signing with 'NotchIsland Dev' failed — falling back to ad-hoc (permissions will reset)"
  else
    echo "note: ad-hoc signed — permissions reset every rebuild. Create a"
    echo "      'NotchIsland Dev' code-signing cert to fix (see README)."
  fi
  codesign -f -s - "$app"
}
