#!/system/bin/sh
# KeepStrong — one full orchestration pass.
#
# The single pipeline shared by the Action button, boot, the hourly loop and
# the WebUI "Sync now". Order matters:
#   0. pif action — (action/boot only) run PlayIntegrityFork's own fetch (Canary)
#                   or pif_beta.sh (pif_source=beta) so the fingerprint is fresh
#   1. keybox     — pull a keybox from your endpoints (first that works)
#   2. pif flags  — re-assert PlayIntegrityFork's STRONG spoof flags
#   3. patch      — derive the attested security patch from the PIF fingerprint
#   4. teesim     — mirror identity + patch + targets + root-of-trust into TEESim
#   5. hma        — point HMA-OSS at the same targets (optional, non-destructive)
#   6. restart    — bounce DroidGuard / Play Store so the new identity takes hold
#
# Usage: sync.sh [action|boot|hourly]
#   action/boot run PIF's own fetch (step 0); hourly skips it to avoid churn.

MODDIR=${0%/*}
. "$MODDIR/common.sh"
. "$MODDIR/detect.sh"
ks_init
MODE="${1:-action}"
# Action / WebUI runs show progress; boot + hourly stay quiet (they go to logcat).
[ "$MODE" = "action" ] && KS_VERBOSE=1
export KS_VERBOSE

ks_on enabled || { ks_say "KeepStrong is disabled — nothing to do."; exit 0; }

# Serialize overlapping boot / hourly / Action syncs with an atomic mkdir lock
# (stale-PID-safe) so parallel runs cannot race on custom.pif.prop or config.json.
LOCK="$KS_DIR/.sync.lock"
_got_lock=0
_wait=0
while [ "$_wait" -lt 15 ]; do
  if mkdir "$LOCK" 2>/dev/null; then
    printf '%s\n' "$$" > "$LOCK/pid" 2>/dev/null
    _got_lock=1; break
  fi
  _lpid=$(cat "$LOCK/pid" 2>/dev/null | tr -cd '0-9')
  if [ -n "$_lpid" ] && ! kill -0 "$_lpid" 2>/dev/null; then
    rm -rf "$LOCK" 2>/dev/null
    continue
  fi
  # Hourly run can skip right away if another sync is already in flight.
  [ "$MODE" = "hourly" ] && { ks_log "sync: another sync (pid ${_lpid:-?}) is running, skipping hourly"; exit 0; }
  sleep 1
  _wait=$((_wait + 1))
done
[ "$_got_lock" = "1" ] || { ks_say "Another KeepStrong sync is already running — try again in a moment."; exit 1; }
trap 'rm -rf "$LOCK"' EXIT INT TERM
unset _got_lock _wait _lpid

ks_say "KeepStrong sync — $MODE"

# Presence state for the WebUI status (action.sh already prints it).
_dir=$(ks_pif_dir) && _kind=$(ks_pif_kind "$_dir") || _kind=none
[ "$_kind" = "installed" ] || { _kind=none; _dir=""; }
st_set pif_kind "$_kind"
ks_teesim_present && st_set teesim present || st_set teesim absent
ks_hma_present && st_set hma present || st_set hma absent

# 0. Trigger PlayIntegrityFork's own fetch so Build carries a fresh fingerprint
#    before we mirror it into TEESimulator. action/boot only (not hourly).
#    Call autopif4.sh directly when present: PIFork's action.sh opens WebUI and
#    exits without fetching on Magisk+KsuWebUI/WebUI X, and sleeps 20s on APatch.
if ks_on run_pif_action && [ "$_kind" != "none" ] && { [ "$MODE" = "action" ] || [ "$MODE" = "boot" ]; }; then
  if [ "$(ks_get pif_source canary)" = "beta" ]; then
    ks_say "[1/6] PlayIntegrityFork: fetching a Pixel Beta print (pif_source=beta)..."
    if _b=$(sh "$MODDIR/pif_beta.sh" 2>/dev/null); then ks_say "      $_b"
    else ks_say "      Beta fetch failed, keeping the current print (see log)"; fi
  elif [ -f "$_dir/autopif4.sh" ]; then
    ks_say "[1/6] PlayIntegrityFork: running autopif4.sh (fresh fingerprint)..."
    _mflag=""; [ -f "$_dir/skipmatchdevice" ] || _mflag="-m"
    _pifsh="/system/bin/sh"; [ -x "$_pifsh" ] || _pifsh="sh"
    if ( set +o standalone 2>/dev/null; unset ASH_STANDALONE; "$_pifsh" "$_dir/autopif4.sh" $_mflag >/dev/null 2>&1 ); then
      ks_log "sync: autopif4.sh finished"
    else
      ks_say "      autopif4.sh failed, keeping the current print"
    fi
    unset _mflag _pifsh
  elif [ -f "$_dir/action.sh" ]; then
    ks_say "[1/6] PlayIntegrityFork: running its action.sh (fresh fingerprint)..."
    _pifsh="/system/bin/sh"; [ -x "$_pifsh" ] || _pifsh="sh"
    ( set +o standalone 2>/dev/null; unset ASH_STANDALONE; MMRL=true "$_pifsh" "$_dir/action.sh" >/dev/null 2>&1 ) || ks_say "      PIFork action.sh failed, keeping the current print"
    unset _pifsh
  else
    ks_say "[1/6] PlayIntegrityFork: no autopif4.sh / action.sh found, skipped"
  fi
else
  ks_say "[1/6] PlayIntegrityFork fetch: skipped ($MODE)"
fi

# 1. keybox
if ks_on auto_keybox; then
  ks_say "[2/6] Keybox: fetching from your endpoints..."
  KS_IN_SYNC=1 sh "$MODDIR/keybox_fetch.sh"; _kbrc=$?
  st_set keybox_rc "$_kbrc"
  case "$_kbrc" in 0) ks_say "      keybox updated";; 2) ks_say "      keybox unchanged / nothing to do";; *) ks_say "      keybox: no update (check endpoints)";; esac
else
  ks_say "[2/6] Keybox: auto_keybox off, skipped"
fi
# Revocation & expiry check — a revoked/expired/AOSP keybox never reaches STRONG.
if [ -s "$TEESIM_KEYBOX" ]; then
  _rev=$(sh "$MODDIR/keybox_check.sh")
  case "$_rev" in
    OK) ks_say "      keybox status: OK (valid, not revoked)";;
    AOSP) ks_say "      !! AOSP TEST KEYBOX (TEESimulator's placeholder) — this will NOT pass STRONG, add a real keybox endpoint";;
    EXPIRED) ks_say "      !! KEYBOX EXPIRED — get a fresh keybox, this will NOT pass STRONG";;
    NOT_YET_VALID) ks_say "      !! KEYBOX NOT YET VALID (check device clock or keybox)";;
    REVOKED:*) ks_say "      !! KEYBOX REVOKED (${_rev#REVOKED:}) — get a fresh keybox, this will NOT pass STRONG";;
    *) ks_say "      keybox status: ${_rev#UNKNOWN:} (could not check)";;
  esac
fi

# 2. PIF flags
if ks_on auto_fp_sync; then
  ks_say "[3/6] PIF flags: re-asserting STRONG flags..."
  _k=$(sh "$MODDIR/pif_sync.sh"); st_set pif_synced "${_k:-none}"
  [ "$_k" = "installed" ] || ks_say "      PlayIntegrityFork not installed, skipped"
else
  ks_say "[3/6] PIF flags: auto_fp_sync off, skipped"
fi

# 3. security patch
if ks_forced_patch >/dev/null; then
  ks_say "[4/6] Security patch: forced to $(ks_forced_patch) (PIFork + TEESimulator)..."
else
  ks_say "[4/6] Security patch: matching to the PIF fingerprint..."
fi
_patch=$(sh "$MODDIR/sync_patch.sh" "$MODE"); ks_say "      attested patch: ${_patch:-unknown}"

# 4. teesim config (identity + patch + targets + root of trust + keybox pickup)
ks_say "[5/6] TEESimulator: writing config + overrides, targeting apps..."
_ts_out=$(sh "$MODDIR/teesim_config.sh")
case "$_ts_out" in
  written)   ks_say "      config.json + overrides.json updated" ;;
  unchanged) ks_say "      config.json + overrides.json unchanged" ;;
  *)         ks_say "      $(ks_teesim_present && echo 'config.json + overrides.json updated' || echo 'teesim not installed — skipped')" ;;
esac
unset _ts_out

# 5. HMA-OSS (optional, preserves your existing config)
if ks_on manage_hma; then
  ks_say "[6/6] HMA-OSS: merging hide template into your config..."
  sh "$MODDIR/hma_sync.sh" >/dev/null
else
  ks_say "[6/6] HMA-OSS: manage_hma off, skipped"
fi

# restart Play Integrity surfaces
if ks_on restart_gms_on_sync; then ks_say "  restarting DroidGuard + Play Store (PIFork killpi.sh)..."; ks_restart_gms; fi

st_set last_sync "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
ks_say "Sync complete — verify with a Play Integrity checker."
