#!/system/bin/sh
# KeepStrong — security-patch sync.
#
# Reads the patch PIFork spoofs (ro.build.version.security_patch, falling back
# to SECURITY_PATCH, in custom.pif.prop) and writes it to
# $KS_DIR/security_patch.txt (system/vendor/boot), and — when spoof_patch_props
# is on and this is a boot run — pins the ro.*.security_patch props so the
# OS-reported patch matches the attested one. The attested patch level itself is
# consumed by teesim_config.sh; keeping them equal is what stops Play Integrity
# from failing on a Build/attestation mismatch.
#
# No fallback to the device's own patch: if PIFork presents none, attest the
# TEESimulator default rather than a patch Build never claimed.
#
# When the config forces a patch (security_patch=YYYY-MM-DD instead of auto),
# that date is used and also written into PIFork's custom.pif.prop
# (SECURITY_PATCH, plus ro.build.version.security_patch if present), so Build
# and attestation still agree. PIFork's own fetch rewrites that file, which is
# why this runs after it on every pass.
#
# Usage: sync_patch.sh [boot]

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init
MODE="${1:-}"

if DOT=$(ks_forced_patch); then
  _src=$(ks_pif_src) && {
    _bb=$(ks_busybox); SED_I="sed -i"; [ -n "$_bb" ] && SED_I="$_bb sed -i"
    if grep -q '^SECURITY_PATCH=' "$_src"; then $SED_I "s|^SECURITY_PATCH=.*|SECURITY_PATCH=$DOT|" "$_src"
    else printf 'SECURITY_PATCH=%s\n' "$DOT" >> "$_src"; fi
    grep -q '^ro\.build\.version\.security_patch=' "$_src" && \
      $SED_I "s|^ro\.build\.version\.security_patch=.*|ro.build.version.security_patch=$DOT|" "$_src"
    ks_log "sync_patch: forced patch $DOT written to PIFork's custom.pif.prop"
    unset _bb SED_I
  }
  unset _src
else
  DOT=$(ks_pif_patch) || DOT=""
fi
if [ -z "$DOT" ]; then
  ks_log "sync_patch: PIFork carries no usable security patch, skipping"
  exit 1
fi

mkdir -p "$KS_DIR" 2>/dev/null
printf 'system=%s\nvendor=%s\nboot=%s\n' "$DOT" "$DOT" "$DOT" > "$KS_DIR/security_patch.txt"

if { [ "$MODE" = "boot" ] || [ "$MODE" = "action" ]; } && ks_on spoof_patch_props && _have_resetprop; then
  for _p in ro.build.version.security_patch ro.vendor.build.security_patch \
            ro.system.build.version.security_patch ro.build.version.real_security_patch; do
    _cur=$(resetprop "$_p" 2>/dev/null)
    [ -n "$_cur" ] && [ "$_cur" != "$DOT" ] && resetprop -n "$_p" "$DOT" 2>/dev/null
  done
  unset _p _cur
fi
printf '%s\n' "$DOT"
