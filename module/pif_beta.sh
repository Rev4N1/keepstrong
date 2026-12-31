#!/system/bin/sh
# KeepStrong — Pixel Beta fingerprint for PlayIntegrityFork.
#
# PIFork's own autopif4.sh only generates Canary prints. When pif_source=beta,
# sync.sh runs this instead: it reads the newest Android Beta OTA list from
# developer.android.com, downloads only the first few KB of one device's OTA
# zip (its META-INF metadata carries the exact post-build fingerprint and
# security-patch-level), and installs it as PIFork's custom.pif.prop through
# PIFork's own migrate.sh, keeping your Advanced Settings (spoof* flags).
#
# Device: config beta_device = empty/random (default), "match" (this phone's
# codename if it is in the Beta list), or a codename such as tangorpro.
#
# Prints "<fingerprint> <patch>" on success; rc 1 and a log line on failure.

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init

fail() { ks_log "pif_beta: $*"; echo "failed: $*" >&2; exit 1; }

PIFDIR=$(ks_pif_dir) || fail "PlayIntegrityFork not installed"
[ "$(ks_pif_kind "$PIFDIR")" = "installed" ] || fail "PlayIntegrityFork not recognised"
[ -f "$PIFDIR/migrate.sh" ] || fail "PIFork migrate.sh not found"

W="$KS_DIR/pifbeta"; rm -rf "$W"; mkdir -p "$W" || fail "cannot create $W"
trap 'rm -rf "$W"' EXIT INT TERM
cd "$W" || fail "cannot enter $W"

_abs_url() { case "$1" in http://*|https://*) printf '%s' "$1" ;; *) printf '%s%s' "$DEV_URL" "$1" ;; esac; }
DEV_URL="https://developer.android.com"
ks_fetch versions.html "$DEV_URL/about/versions" || fail "cannot reach developer.android.com"
LATEST=$(grep -B4 -A2 'data-icon="preview' versions.html | grep -o 'href="/about/versions/.*[0-9]"' | cut -d\" -f2 | head -1)
[ -n "$LATEST" ] || LATEST=$(grep -oE 'href="/about/versions/[0-9]{2}"' versions.html | cut -d\" -f2 | sort -ru | head -1)
[ -n "$LATEST" ] || fail "no Beta found on the versions page"
ks_fetch latest.html "$(_abs_url "$LATEST")" || fail "cannot read $LATEST"
OTA_PAGE=$(grep -o 'href="[^"]*download-ota[^"]*"' latest.html | cut -d\" -f2 | sort -ru | head -1)
[ -n "$OTA_PAGE" ] || fail "no OTA download page under $LATEST"
ks_fetch ota.html "$(_abs_url "$OTA_PAGE")" || fail "cannot read $OTA_PAGE"

# "codename|Model name" for every device in the Beta, in page order.
grep -A1 '<tr id=' ota.html | awk '
  /<tr id=/ { sub(/.*<tr id="/, ""); sub(/".*/, ""); id=$0; next }
  id != "" && /<td>/ { sub(/.*<td>/, ""); sub(/<\/td>.*/, ""); print id "|" $0; id="" }' > devices.txt
[ -s devices.txt ] || fail "no devices in the Beta OTA list"
PREFIX=$(grep -m1 -o 'https://[^"]*/ota/[^"]*_beta[^"]*\.zip' ota.html | sed 's;\(.*\)/.*;\1;')
[ -n "$PREFIX" ] || fail "no OTA download link found"

WANT=$(ks_get beta_device "" | tr -cd 'a-z0-9_')
case "$WANT" in
  match) WANT=$(getprop ro.product.device 2>/dev/null) ;;
  random) WANT="" ;;
esac
DEVICE=""
[ -n "$WANT" ] && grep -q "^$WANT|" devices.txt && DEVICE="$WANT"
if [ -z "$DEVICE" ]; then
  [ -n "$WANT" ] && ks_log "pif_beta: '$WANT' is not in this Beta, picking a random device"
  _n=$(wc -l < devices.txt | tr -d ' ')
  _r=$(od -An -N2 -tu2 /dev/urandom 2>/dev/null | tr -cd '0-9')
  [ -n "$_r" ] || _r=$(( $(date +%s 2>/dev/null || echo 1) + $$ ))
  DEVICE=$(sed -n "$((_r % _n + 1))p" devices.txt | cut -d'|' -f1)
fi
MODEL=$(grep "^$DEVICE|" devices.txt | head -1 | cut -d'|' -f2-)

ZIP=$(grep -o ">${DEVICE}_beta-ota-[^<]*\.zip<" ota.html | head -1 | tr -d '<>')
[ -n "$ZIP" ] || fail "no OTA zip for $DEVICE"
# Only the start of the zip is needed: META-INF/com/android/metadata comes first.
if command -v curl >/dev/null 2>&1; then
  ks_bounded 45 curl -fsL --connect-timeout 15 --max-time 40 -r 0-8191 -o meta.bin "$PREFIX/$ZIP" 2>/dev/null
fi
if ! grep -aq 'post-build=' meta.bin 2>/dev/null; then
  _bb=$(ks_busybox)
  ( ulimit -f 16; if [ -n "$_bb" ]; then ks_bounded 45 "$_bb" wget -q -T 20 -O meta.bin "$PREFIX/$ZIP"; else ks_bounded 45 wget -q -T 20 -O meta.bin "$PREFIX/$ZIP"; fi ) 2>/dev/null
fi
FP=$(grep -am1 'post-build=' meta.bin 2>/dev/null | sed 's/.*post-build=//' | tr -d '\r')
PATCH=$(grep -am1 'security-patch-level=' meta.bin 2>/dev/null | sed 's/.*security-patch-level=//' | tr -d '\r')
case "$FP" in google/*/*:*/*/*:user/release-keys) : ;; *) fail "could not read the fingerprint from $ZIP" ;; esac
case "$PATCH" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) : ;; *) fail "could not read the security patch from $ZIP" ;; esac
PRODUCT=$(printf '%s' "$FP" | cut -d/ -f2)

# First API level, as PIFork's autopif4.sh sets it.
case "$DEVICE" in
  bluejay) SDK=32 ;;
  panther|cheetah|lynx|felix|tangorpro) SDK=33 ;;
  shiba|husky|akita|tokay|caiman|komodo|comet) SDK=34 ;;
  tegu|stallion) SDK=35 ;;
  frankel|blazer|mustang|rango) SDK=36 ;;
  cubs|grizzly|kodiak|yogi) SDK=37 ;;
  *) SDK=37 ;;
esac

cat > pif.prop <<EOF
MANUFACTURER=Google
MODEL=$MODEL
FINGERPRINT=$FP
PRODUCT=$PRODUCT
DEVICE=$DEVICE
SECURITY_PATCH=$PATCH
DEVICE_INITIAL_SDK_INT=$SDK
EOF

rm -f custom.pif.prop custom.pif.json
sh "$PIFDIR/migrate.sh" -i pif.prop >/dev/null 2>&1
[ -s custom.pif.prop ] && grep -q '^FINGERPRINT=' custom.pif.prop || fail "PIFork migrate.sh produced no custom.pif.prop"

# Keep the user's Advanced Settings from the current file, like autopif4 does.
OLD="$PIFDIR/custom.pif.prop"
if [ -f "$OLD" ]; then
  for _s in spoofBuild spoofProps spoofProvider spoofSignature spoofVendingFinger spoofVendingSdk verboseLogs; do
    _v=$(grep -m1 "^$_s=" "$OLD" | cut -d= -f2- | cut -d'#' -f1 | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    if [ -n "$_v" ]; then
      _hit=0
      { while IFS= read -r _l || [ -n "$_l" ]; do
          case "$_l" in
            "$_s="*) if [ "$_hit" = 0 ]; then printf '%s=%s\n' "$_s" "$_v"; _hit=1; fi ;;
            *) printf '%s\n' "$_l" ;;
          esac
        done < custom.pif.prop
        if [ "$_hit" = 0 ]; then printf '%s=%s\n' "$_s" "$_v"; fi
      } > custom.pif.prop.tmp && mv -f custom.pif.prop.tmp custom.pif.prop
      rm -f custom.pif.prop.tmp
    fi
  done
  cp -f "$OLD" "$OLD.bak"
fi
printf '\n# Pixel Beta print installed by KeepStrong (%s)\n' "$(date '+%Y-%m-%d' 2>/dev/null)" >> custom.pif.prop
cp -f custom.pif.prop "$OLD" || fail "cannot write $OLD"

ks_log "pif_beta: $MODEL ($DEVICE) $FP patch $PATCH"
printf '%s %s\n' "$FP" "$PATCH"
