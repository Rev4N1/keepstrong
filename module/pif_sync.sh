#!/system/bin/sh
# KeepStrong — keep the user's PlayIntegrityFork in STRONG shape.
#
# PlayIntegrityFork's own autopif rewrites custom.pif.prop on every fetch/Action
# and can reset spoof flags. When reassert_pif_flags is on we set ONLY the three
# flags STRONG depends on:
#   spoofBuild=1
#   spoofProps=1
#   spoofVendingFinger:
#     - config vending_fingerprint set to a custom fingerprint -> that string
#     - config vending_fingerprint=0 / off / rom               -> 0
#     - config vending_fingerprint=1 / pif                     -> 1
#     - config vending_fingerprint empty / auto (default):
#         preserves any custom fingerprint already in custom.pif.prop;
#         otherwise 1 on SDK 33+ (Android 13+), 0 on SDK 32 and older.
# Every other flag (spoofProvider, spoofSignature, spoofVendingSdk, ...) is left
# exactly as PIFork wrote it.
#
# Also repairs any literal "\n# ..." comment lines that autopif4.sh can emit
# when invoked under BusyBox ash instead of /system/bin/sh (mksh).
#
# Prints "installed" / "none" so callers can report what was synced.

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init

_dir=$(ks_pif_dir) || { echo none; exit 0; }
[ "$(ks_pif_kind "$_dir")" = "installed" ] || { echo none; exit 0; }

_src=$(ks_pif_src) || { ks_log "pif_sync: custom.pif.prop has no FINGERPRINT yet, flags not touched"; echo installed; exit 0; }

# Atomic, metacharacter-safe key=value writer for custom.pif.prop.
_pif_set() {
  _ps_f="$1"; _ps_k="$2"; _ps_v="$3"; _ps_t="${_ps_f}.tmp.$$"; _ps_hit=0
  { while IFS= read -r _ps_l || [ -n "$_ps_l" ]; do
      case "$_ps_l" in
        "$_ps_k="*) if [ "$_ps_hit" = 0 ]; then printf '%s=%s\n' "$_ps_k" "$_ps_v"; _ps_hit=1; fi ;;
        *) printf '%s\n' "$_ps_l" ;;
      esac
    done < "$_ps_f"
    if [ "$_ps_hit" = 0 ]; then printf '%s=%s\n' "$_ps_k" "$_ps_v"; fi
  } > "$_ps_t" 2>/dev/null && mv -f "$_ps_t" "$_ps_f" 2>/dev/null && chmod 0644 "$_ps_f" 2>/dev/null
  rm -f "$_ps_t" 2>/dev/null
  unset _ps_f _ps_k _ps_v _ps_t _ps_hit _ps_l
}

# Repair literal "\n# ..." lines (e.g. "\n# Canary Released: ...\n# Estimated Expiry: ...").
if grep -qF '\n#' "$_src" 2>/dev/null; then
  _awk=$(ks_awk)
  if [ -n "$_awk" ] && $_awk '{ gsub(/\\n#/, "\n#"); print }' "$_src" > "$_src.tmp.$$" 2>/dev/null && [ -s "$_src.tmp.$$" ]; then
    mv -f "$_src.tmp.$$" "$_src" 2>/dev/null
    chmod 0644 "$_src" 2>/dev/null
    ks_log "pif_sync: fixed literal \\n comment line(s) in custom.pif.prop"
  else
    rm -f "$_src.tmp.$$" 2>/dev/null
  fi
  unset _awk
fi

_vf=$(ks_get vending_fingerprint "" | tr -d '\r\n' | sed 's/["\\]//g; s/[[:cntrl:]]//g; s/^[[:space:]]*//; s/[[:space:]]*$//')

if ks_on reassert_pif_flags; then
  _sdk=$(getprop ro.build.version.sdk 2>/dev/null)
  case "$_vf" in
    ""|auto|AUTO|Auto)
      _cur=""
      [ "${KS_VENDING_RESET:-0}" = "1" ] || \
        _cur=$(sed -n 's/^spoofVendingFinger=//p' "$_src" 2>/dev/null | head -1 | cut -d'#' -f1 | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
      case "$_cur" in
        ""|0|1)
          _svf=1
          case "$_sdk" in ''|*[!0-9]*) : ;; *) [ "$_sdk" -le 32 ] && _svf=0 ;; esac
          ;;
        *) _svf="$_cur" ;;
      esac
      unset _cur
      ;;
    0|off|OFF|Off|rom|ROM) _svf=0 ;;
    1|pif|PIF)             _svf=1 ;;
    *)                     _svf="$_vf" ;;
  esac
  _pif_set "$_src" spoofBuild 1
  _pif_set "$_src" spoofProps 1
  _pif_set "$_src" spoofVendingFinger "$_svf"
  ks_log "pif_sync: spoofBuild=1 spoofProps=1 spoofVendingFinger=$_svf (SDK ${_sdk:-?}); other flags untouched"
  unset _svf _sdk
elif [ -n "$_vf" ] || [ "${KS_VENDING_RESET:-0}" = "1" ]; then
  case "$_vf" in
    ""|auto|AUTO|Auto)
      if [ "${KS_VENDING_RESET:-0}" = "1" ]; then
        _svf=1
        _sdk=$(getprop ro.build.version.sdk 2>/dev/null)
        case "$_sdk" in ''|*[!0-9]*) : ;; *) [ "$_sdk" -le 32 ] && _svf=0 ;; esac
        _pif_set "$_src" spoofVendingFinger "$_svf"
        ks_log "pif_sync: spoofVendingFinger=$_svf (vending_fingerprint reset to auto)"
        unset _svf _sdk
      fi ;;
    0|off|OFF|Off|rom|ROM)
      _pif_set "$_src" spoofVendingFinger 0
      ks_log "pif_sync: spoofVendingFinger=0 (vending_fingerprint config)" ;;
    1|pif|PIF)
      _pif_set "$_src" spoofVendingFinger 1
      ks_log "pif_sync: spoofVendingFinger=1 (vending_fingerprint config)" ;;
    *)
      _pif_set "$_src" spoofVendingFinger "$_vf"
      ks_log "pif_sync: spoofVendingFinger=$_vf (vending_fingerprint config)" ;;
  esac
fi
unset _vf

printf 'installed\n'
