#!/system/bin/sh
# KeepStrong — WebUI backend. The page calls `sh webui.sh <cmd> [args]` through
# the root manager's ksu.exec bridge. All output on stdout.
#
#   status            -> one-line JSON: presence, settings, last sync
#   get KEY           -> raw value
#   set KEY VALUE     -> persist a setting
#   patch-set DATE    -> force the security patch (YYYY-MM-DD) or "auto"
#   vending-set <b64> -> set vending_fingerprint ("", "0", "1", or custom fp)
#   apps-get          -> contents of apps.list
#   apps-set <b64>    -> replace apps.list from base64
#   urls-get          -> keybox endpoints, one per line (file + legacy value)
#   urls-set <b64>    -> replace keybox.urls from base64
#   hide-get          -> HMA extra hide-list (hma_hide.list)
#   hide-set <b64>    -> replace hma_hide.list from base64
#   sync              -> run one full sync, stream the pipeline log
#   log               -> tail of the log
#   version           -> module version

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init

_jesc() { printf '%s' "$1" | tr -d '\r\n' | sed 's/[[:cntrl:]]//g; s/\\/\\\\/g; s/"/\\"/g'; }
_bool() { if [ "$1" = present ] || [ "$1" = "1" ]; then echo true; else echo false; fi; }
_b64_write() {
  _bw_dst="$1"; _bw_data="$2"; _bw_tmp="${_bw_dst}.tmp.$$"
  if [ -z "$_bw_data" ]; then
    : > "$_bw_tmp" && mv -f "$_bw_tmp" "$_bw_dst"
  elif printf '%s' "$_bw_data" | ks_base64_d > "$_bw_tmp"; then
    mv -f "$_bw_tmp" "$_bw_dst"
  else
    rm -f "$_bw_tmp" 2>/dev/null; unset _bw_dst _bw_data _bw_tmp; return 1
  fi
  unset _bw_dst _bw_data _bw_tmp; return 0
}
_apply_targets() {
  ks_on enabled || return 0
  sh "$MODDIR/teesim_config.sh" >/dev/null 2>&1
  ks_on manage_hma && sh "$MODDIR/hma_sync.sh" >/dev/null 2>&1
  return 0
}

cmd="$1"; shift 2>/dev/null

case "$cmd" in
  status)
    _dir=$(ks_pif_dir 2>/dev/null) && _kind=$(ks_pif_kind "$_dir" 2>/dev/null) || _kind=none
    [ "$_kind" = "installed" ] || _kind=none
    _tee=absent; ks_teesim_present && _tee=present
    _hma=absent; ks_hma_present && _hma=present
    _hmacfg=false; ks_hma_config >/dev/null 2>&1 && _hmacfg=true
    _kb=false; [ -s "$TEESIM_KEYBOX" ] && _kb=true
    printf '{'
    printf '"pif":"%s",' "$_kind"
    printf '"teesim":%s,' "$(_bool "$_tee")"
    printf '"hma":%s,' "$(_bool "$_hma")"
    printf '"hma_config":%s,' "$_hmacfg"
    printf '"keybox":%s,' "$_kb"
    printf '"keybox_revoked":"%s",' "$(_jesc "$(st_get keybox_revoked)")"
    printf '"keybox_serial":"%s",' "$(_jesc "$(st_get keybox_serial)")"
    printf '"last_sync":"%s",' "$(_jesc "$(st_get last_sync)")"
    printf '"enabled":%s,' "$(_bool "$(ks_get enabled 0)")"
    printf '"auto_keybox":%s,' "$(_bool "$(ks_get auto_keybox 0)")"
    printf '"auto_fp_sync":%s,' "$(_bool "$(ks_get auto_fp_sync 0)")"
    printf '"reassert_pif_flags":%s,' "$(_bool "$(ks_get reassert_pif_flags 0)")"
    printf '"run_pif_action":%s,' "$(_bool "$(ks_get run_pif_action 0)")"
    printf '"auto_target":%s,' "$(_bool "$(ks_get auto_target 0)")"
    printf '"manage_hma":%s,' "$(_bool "$(ks_get manage_hma 0)")"
    printf '"restart_gms_on_sync":%s,' "$(_bool "$(ks_get restart_gms_on_sync 0)")"
    printf '"spoof_boot_state":%s,' "$(_bool "$(ks_get spoof_boot_state 0)")"
    printf '"spoof_patch_props":%s,' "$(_bool "$(ks_get spoof_patch_props 0)")"
    printf '"teesim_mode":"%s",' "$(_jesc "$(ks_get teesim_mode generation)")"
    printf '"pif_source":"%s",' "$(_jesc "$(ks_get pif_source canary)")"
    printf '"beta_device":"%s",' "$(_jesc "$(ks_get beta_device)")"
    printf '"vending_fingerprint":"%s",' "$(_jesc "$(ks_get vending_fingerprint)")"
    printf '"security_patch":"%s",' "$(_jesc "$(ks_get security_patch auto)")"
    printf '"interval_sec":"%s",' "$(_jesc "$(ks_get interval_sec 3600)")"
    _n=$({ [ -f "$KS_DIR/keybox.urls" ] && cat "$KS_DIR/keybox.urls"; _lv=$(ks_get keybox_url); [ -n "$_lv" ] && printf '%s\n' "$_lv"; } \
      | tr -d '\r' | awk 'NF && !/^[[:space:]]*#/ && !seen[$0]++ { n++ } END { print n+0 }' 2>/dev/null)
    printf '"keybox_url_count":%s' "${_n:-0}"
    printf '}\n'
    ;;
  get) ks_get "$1" "$2" ;;
  set)
    ks_set "$1" "$2" || { echo err >&2; exit 1; }
    if ks_on enabled; then
      case "$1" in
        teesim_mode)
          sh "$MODDIR/teesim_config.sh" >/dev/null 2>&1
          ks_restart_gms >/dev/null 2>&1 ;;
        auto_target)
          _apply_targets ;;
        manage_hma)
          [ "$2" = "1" ] && sh "$MODDIR/hma_sync.sh" >/dev/null 2>&1 ;;
        reassert_pif_flags)
          if [ "$2" = "1" ]; then
            sh "$MODDIR/pif_sync.sh" >/dev/null 2>&1
            ks_restart_gms >/dev/null 2>&1
          fi ;;
        spoof_boot_state)
          if [ "$2" = "1" ]; then
            sh "$MODDIR/post-fs-data.sh" >/dev/null 2>&1
            sh "$MODDIR/teesim_config.sh" >/dev/null 2>&1
          fi ;;
        spoof_patch_props)
          [ "$2" = "1" ] && sh "$MODDIR/sync_patch.sh" action >/dev/null 2>&1 ;;
      esac
    fi
    echo ok ;;
  patch-set)
    # "auto"/empty -> follow PIFork; otherwise must be a valid YYYY-MM-DD.
    case "$1" in
      ''|auto|AUTO|Auto) ks_set security_patch auto; _p=auto ;;
      *) _old=$(ks_get security_patch auto); ks_set security_patch "$(printf '%s' "$1" | tr -cd '0-9-')"
         if _p=$(ks_forced_patch); then ks_set security_patch "$_p"
         else ks_set security_patch "$_old"; echo invalid; unset _old _p; exit 0; fi
         unset _old ;;
    esac
    if ks_on enabled; then
      sh "$MODDIR/sync_patch.sh" action >/dev/null 2>&1
      sh "$MODDIR/teesim_config.sh" >/dev/null 2>&1
      ks_restart_gms >/dev/null 2>&1
    fi
    printf '%s\n' "$_p"
    unset _p ;;
  vending-set)
    _v=""; _rst=0
    if [ -n "$1" ]; then
      _v=$(printf '%s' "$1" | ks_base64_d | tr -d '\r\n' | sed 's/["\\]//g; s/[[:cntrl:]]//g; s/^[[:space:]]*//; s/[[:space:]]*$//') || { echo err >&2; exit 1; }
    fi
    case "$_v" in
      ''|auto|AUTO|Auto) ks_set vending_fingerprint ""; _rst=1; _out=auto ;;
      0|off|OFF|Off|rom|ROM) ks_set vending_fingerprint "0"; _out=0 ;;
      1|pif|PIF) ks_set vending_fingerprint "1"; _out=1 ;;
      *) ks_set vending_fingerprint "$_v"; _out="$_v" ;;
    esac
    # Apply immediately to custom.pif.prop and bounce Play Store / DroidGuard.
    if ks_on enabled; then
      KS_VENDING_RESET="$_rst" sh "$MODDIR/pif_sync.sh" >/dev/null 2>&1
      ks_restart_gms >/dev/null 2>&1
    fi
    printf '%s\n' "$_out"
    unset _v _rst _out ;;
  apps-get) [ -f "$KS_DIR/apps.list" ] && cat "$KS_DIR/apps.list" || echo "" ;;
  apps-set)
    _b64_write "$KS_DIR/apps.list" "$1" || { echo err >&2; exit 1; }
    _apply_targets
    echo ok ;;
  urls-get)
    # Merge the list file with the legacy single value, de-duplicated.
    { [ -f "$KS_DIR/keybox.urls" ] && cat "$KS_DIR/keybox.urls"; _lv=$(ks_get keybox_url); [ -n "$_lv" ] && printf '%s\n' "$_lv"; } \
      | tr -d '\r' | awk 'NF && !/^[[:space:]]*#/ && !seen[$0]++' ;;
  urls-set)
    _b64_write "$KS_DIR/keybox.urls" "$1" || { echo err >&2; exit 1; }
    # The list supersedes the single legacy value; clear it to avoid confusion.
    ks_set keybox_url ""
    echo ok ;;
  hide-get) [ -f "$KS_DIR/hma_hide.list" ] && cat "$KS_DIR/hma_hide.list" || echo "" ;;
  hide-set)
    _b64_write "$KS_DIR/hma_hide.list" "$1" || { echo err >&2; exit 1; }
    if ks_on enabled && ks_on manage_hma; then
      sh "$MODDIR/hma_sync.sh" >/dev/null 2>&1
    fi
    echo ok ;;
  check-kb) sh "$MODDIR/keybox_check.sh" ;;
  sync) sh "$MODDIR/sync.sh" action 2>&1; echo "---"; echo "sync complete" ;;
  log)
    _lf="$KS_LOGS/keepstrong.log"
    if [ -s "$_lf" ]; then
      # Last 200 lines, control characters stripped so the WebUI bridge never chokes.
      tail -n 200 "$_lf" 2>/dev/null | sed "s/[[:cntrl:]]//g"
    else
      echo "(no log yet at $_lf: run Sync or the Action once)"
    fi ;;
  version) grep '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2 ;;
  *) echo "unknown command: $cmd" >&2; exit 1 ;;
esac
