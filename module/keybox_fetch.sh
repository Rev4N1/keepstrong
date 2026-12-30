#!/system/bin/sh
# KeepStrong — fetch the attestation keybox from YOUR endpoints.
#
# Endpoints come from $KS_DIR/keybox.urls (one URL per line, tried in order),
# with the legacy single `keybox_url` config value appended if set. The first
# endpoint that returns a valid keybox wins — so put your own first and add
# public mirrors below it as fallbacks in case yours drops. A fresh install is
# seeded with public mirrors (see KS_SEED_URLS in common.sh).
#
# Each payload may be raw keybox XML or base64-encoded XML (both accepted). A
# valid keybox is hashed against the on-disk file to avoid needless rewrites,
# then atomically installed at /data/adb/teesim/keybox.xml and the TEESimulator
# config is rewritten so the daemon re-reads it.
#
# Exit: 0 updated | 2 unchanged / nothing to do | 1 all endpoints failed.

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init

ks_on auto_keybox || { ks_log "keybox_fetch: auto_keybox off, skipping"; exit 2; }
ks_teesim_present || { ks_log "keybox_fetch: TEESimulator not installed, skipping"; exit 2; }

# Build the endpoint list: keybox.urls file first, then the legacy single value.
URLS=""
if [ -f "$KS_DIR/keybox.urls" ]; then
  while IFS= read -r _u || [ -n "$_u" ]; do
    _u=$(printf '%s' "$_u" | tr -d ' \t\r')
    case "$_u" in ''|'#'*) continue ;; esac
    URLS="$URLS$_u
"
  done < "$KS_DIR/keybox.urls"
fi
_legacy=$(ks_get keybox_url "")
[ -n "$_legacy" ] && case "$URLS" in *"$_legacy"*) : ;; *) URLS="$URLS$_legacy"'
' ;; esac

[ -n "$URLS" ] || { ks_log "keybox_fetch: no endpoints set, skipping"; exit 2; }

mkdir -p "$TEESIM_DIR" 2>/dev/null
TMP=$(mktemp -d 2>/dev/null || { mkdir -p "$KS_DIR/.kb.$$"; echo "$KS_DIR/.kb.$$"; })
trap 'rm -rf "$TMP"' EXIT INT TERM

# Turn $TMP/raw into a validated $TMP/keybox.xml, or fail (rc 1).
_decode_valid() {
  if ks_base64_d < "$TMP/raw" > "$TMP/dec" && head -c 4096 "$TMP/dec" 2>/dev/null | grep -q "Keybox"; then
    cp -f "$TMP/dec" "$TMP/keybox.xml"; return 0
  elif head -c 4096 "$TMP/raw" 2>/dev/null | grep -q "Keybox"; then
    cp -f "$TMP/raw" "$TMP/keybox.xml"; return 0
  fi
  return 1
}

# A download cut off partway still starts like a keybox, so the check above
# passes; only a complete one ends with the closing tag. Also refuse the public
# AOSP test keybox, expired certs, or revoked keys so fallback endpoints get tried.
_complete_usable() {
  if ! tail -c 512 "$TMP/keybox.xml" 2>/dev/null | grep -q '</AndroidAttestation>'; then
    ks_log "keybox_fetch: incomplete keybox, no closing tag ($URL)"; return 1
  fi
  if ks_keybox_is_aosp "$TMP/keybox.xml"; then
    ks_log "keybox_fetch: endpoint served the AOSP test keybox, skipped ($URL)"; return 1
  fi
  _chk=$(sh "$MODDIR/keybox_check.sh" --no-state "$TMP/keybox.xml" 2>/dev/null)
  case "$_chk" in
    EXPIRED)       ks_log "keybox_fetch: endpoint keybox is expired, skipped ($URL)"; return 1 ;;
    NOT_YET_VALID) ks_log "keybox_fetch: endpoint keybox not yet valid, skipped ($URL)"; return 1 ;;
    REVOKED:*)     ks_log "keybox_fetch: endpoint keybox is revoked (${_chk#REVOKED:}), skipped ($URL)"; return 1 ;;
    AOSP)          ks_log "keybox_fetch: endpoint served the AOSP test keybox, skipped ($URL)"; return 1 ;;
  esac
  return 0
}

printf '%s\n' "$URLS" | while IFS= read -r URL; do
  [ -n "$URL" ] || continue
  if ! ks_fetch "$TMP/raw" "$URL"; then
    ks_log "keybox_fetch: download failed ($URL)"; continue
  fi
  if ! _decode_valid; then
    ks_log "keybox_fetch: not a keybox ($URL)"; continue
  fi
  _complete_usable || continue
  NEW=$(ks_sha256 < "$TMP/keybox.xml")
  OLD=""; [ -s "$TEESIM_KEYBOX" ] && OLD=$(ks_sha256 < "$TEESIM_KEYBOX")
  if [ -n "$OLD" ] && [ "$OLD" = "$NEW" ]; then
    ks_log "keybox_fetch: already up to date (via $URL)"
    echo 2 > "$TMP/rc"; break
  fi
  if mv -f "$TMP/keybox.xml" "$TEESIM_KEYBOX" 2>/dev/null; then
    chmod 600 "$TEESIM_KEYBOX" 2>/dev/null
    ks_log "keybox_fetch: keybox updated via $URL ($(wc -c < "$TEESIM_KEYBOX" 2>/dev/null) bytes)"
    echo 0 > "$TMP/rc"; break
  fi
  ks_log "keybox_fetch: install failed ($URL)"
done

RC=$(cat "$TMP/rc" 2>/dev/null)
case "$RC" in
  0) [ "${KS_IN_SYNC:-0}" = "1" ] || sh "$MODDIR/teesim_config.sh" >/dev/null 2>&1; exit 0 ;;
  2) exit 2 ;;
  *) ks_log "keybox_fetch: all endpoints failed"; exit 1 ;;
esac
