#!/system/bin/sh
# KeepStrong — keybox health check (AOSP, expiry, Google revocation).
#
# A keybox only yields STRONG while it is a real (non-AOSP) keybox, its certs
# are within their validity window, and its leaf serial is NOT on Google's
# revocation list. Read-only: never edits the keybox.
#
# Cert validity + ASN.1 serial are parsed in busybox-safe POSIX awk (no openssl
# needed). Method adapted from Specter (GPL-3.0).
#
# Usage: keybox_check.sh [--no-state] [keybox.xml]
# Prints one of: OK | REVOKED:<reason> | EXPIRED | NOT_YET_VALID | AOSP | UNKNOWN:<why>.
# Unless --no-state is passed, updates state keys keybox_revoked / keybox_serial
# / keybox_checked for the WebUI.

MODDIR=${0%/*}
. "$MODDIR/common.sh"
ks_init

NO_STATE=0
if [ "${1:-}" = "--no-state" ]; then
  NO_STATE=1; shift
fi
KB="${1:-$TEESIM_KEYBOX}"
GOOGLE_URL="https://android.googleapis.com/attestation/status?encrypted=0"
CACHE="$KS_DIR/.revocation.json"
CACHE_TTL=21600   # 6h

_st() { [ "$NO_STATE" = "1" ] || st_set "$1" "$2"; }

if [ ! -s "$KB" ]; then
  _st keybox_revoked ""
  _st keybox_serial ""
  echo "UNKNOWN:no keybox"
  [ "$NO_STATE" = "1" ] || ks_log "keybox_check: no keybox at $KB"
  exit 2
fi

# The AOSP test keybox is never on the revocation list but never gives STRONG.
if ks_keybox_is_aosp "$KB"; then
  _st keybox_revoked aosp
  _st keybox_serial ""
  _st keybox_checked "$(date '+%Y-%m-%d %H:%M' 2>/dev/null)"
  echo "AOSP"
  [ "$NO_STATE" = "1" ] || ks_log "keybox_check: this is the AOSP test keybox (public key), it will NOT pass STRONG; add a real keybox endpoint"
  exit 1
fi

_awk=$(ks_awk) || { echo "UNKNOWN:no awk"; exit 2; }
_od="od"
command -v od >/dev/null 2>&1 || { _bb=$(ks_busybox); [ -n "$_bb" ] && _od="$_bb od"; }

TMP=$(mktemp -d 2>/dev/null || { mkdir -p "$KS_DIR/.kbc.$$"; echo "$KS_DIR/.kbc.$$"; })
trap 'rm -rf "$TMP"' EXIT INT TERM

# --- split PEM certificates (handles minified single-line XML too) ---------
$_awk -v dir="$TMP" '
  {
    gsub(/-----BEGIN CERTIFICATE-----/, "\n-----BEGIN CERTIFICATE-----\n")
    gsub(/-----END CERTIFICATE-----/, "\n-----END CERTIFICATE-----\n")
    m = split($0, parts, "\n")
    for (i = 1; i <= m; i++) {
      line = parts[i]
      if (line == "-----BEGIN CERTIFICATE-----") {
        if (inside) { bad = 1; exit }
        inside = 1; n++; next_f = dir "/c" n; continue
      }
      if (line == "-----END CERTIFICATE-----") {
        if (!inside) { bad = 1; exit }
        close(next_f); inside = 0; continue
      }
      if (inside) {
        gsub(/[[:space:]]/, "", line)
        if (line != "") print line > next_f
      }
    }
  }
  END { if (bad || inside || !n) exit 1; print n }
' "$KB" > "$TMP/count" 2>/dev/null || { echo "UNKNOWN:no certificate"; exit 2; }
_ncerts=$(cat "$TMP/count" 2>/dev/null)
case "$_ncerts" in ''|*[!0-9]*|0) echo "UNKNOWN:no certificate"; exit 2 ;; esac

# --- parse leaf serial + validity of every cert in the chain ---------------
_now=$(date -u +%Y%m%d%H%M%S 2>/dev/null)
case "$_now" in [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) : ;; *) _now="" ;; esac

_serial=""
_i=1
: > "$TMP/certs.res"
while [ "$_i" -le "$_ncerts" ]; do
  _hex=$(ks_base64_d < "$TMP/c$_i" | $_od -An -v -tx1 2>/dev/null | tr -d ' \n')
  if [ -z "$_hex" ]; then
    [ "$_i" -eq 1 ] && { echo "UNKNOWN:decode failed"; exit 2; }
    break
  fi
  _info=$(printf '%s' "$_hex" | $_awk -v now="$_now" '
    function byte(p) { return index("0123456789abcdef", substr(hex,p,1))-1 }
    function number(p) { return byte(p)*16+byte(p+1) }
    function tlv(p, limit,  len,n,i) {
      if (p+3>limit || byte(p)<0 || byte(p+1)<0) return 0
      tag=substr(hex,p,2); len=number(p+2); p+=4
      if (len>=128) {
        n=len-128; if (n<1 || n>4 || p+n*2-1>limit) return 0
        len=0; for (i=0;i<n;i++) len=len*256+number(p+i*2); p+=n*2
      }
      start=p; end=p+len*2-1; nextpos=end+1
      return end<=limit
    }
    function xtime(p,e,  s,i,c,y) {
      s=""; for (i=p;i<=e;i+=2) { c=number(i); if(c<0 || c>127) return ""; s=s sprintf("%c",c) }
      if (tag=="17" && s ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]Z$/) {
        y=substr(s,1,2)+0; return (y>=50 ? "19" : "20") substr(s,1,12)
      }
      if (tag=="18" && s ~ /^[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]Z$/) return substr(s,1,14)
      return ""
    }
    { hex=tolower($0); limit=length(hex)
      if (!tlv(1,limit) || tag!="30" || nextpos!=limit+1) exit 1
      if (!tlv(start,end) || tag!="30") exit 1
      tbsend=end; p=start
      if (!tlv(p,tbsend)) exit 1
      if (tag=="a0") { p=nextpos; if (!tlv(p,tbsend)) exit 1 }
      if (tag!="02") exit 1
      ser=substr(hex,start,end-start+1); sub(/^(00)+/,"",ser); if(ser=="") ser="00"
      # signature AlgorithmIdentifier, issuer, validity, subject
      p=nextpos; if (!tlv(p,tbsend) || tag!="30") exit 1
      p=nextpos; ip=p; if (!tlv(p,tbsend) || tag!="30") exit 1
      issuer=substr(hex,ip,nextpos-ip)
      p=nextpos; if (!tlv(p,tbsend) || tag!="30") exit 1
      vnext=nextpos; vend=end; p=start
      if (!tlv(p,vend)) exit 1; before=xtime(start,end); p=nextpos
      if (!tlv(p,vend)) exit 1; after=xtime(start,end)
      if (before=="" || after=="" || before>after) exit 1
      p=vnext; sp=p; if (!tlv(p,tbsend) || tag!="30") exit 1
      subject=substr(hex,sp,nextpos-sp)
      if (now=="") st="valid"
      else if (now<before) st="not_yet_valid"
      else if (now>after) st="expired"
      else st="valid"
      print ser "|" st "|" issuer "|" subject
    }')
  if [ -z "$_info" ]; then
    [ "$_i" -eq 1 ] && { echo "UNKNOWN:serial parse failed"; [ "$NO_STATE" = "1" ] || ks_log "keybox_check: could not parse leaf cert"; exit 2; }
    break
  fi
  [ "$_i" -eq 1 ] && _serial=$(printf '%s' "$_info" | cut -d'|' -f1)
  printf '%s\n' "$_info" >> "$TMP/certs.res"
  _i=$((_i + 1))
done
[ -n "$_serial" ] || { echo "UNKNOWN:serial parse failed"; exit 2; }
_st keybox_serial "$_serial"

# Self-signed root certificates that anchor another cert in the chain are trust
# anchors; verifiers do not gate on their dates (from Specter).
_validity=$($_awk -F'|' '
  { cst[NR]=$2; cis[NR]=$3; csb[NR]=$4 }
  END {
    for (i=1; i<=NR; i++) {
      if (cst[i]=="valid") continue
      if (cis[i]==csb[i]) {
        anchored=0
        for (j=1; j<=NR; j++) if (j!=i && cis[j]==csb[i]) anchored=1
        if (anchored) continue
      }
      print cst[i]; exit
    }
    print "valid"
  }' "$TMP/certs.res")

if [ "$_validity" = "expired" ]; then
  _st keybox_checked "$(date '+%Y-%m-%d %H:%M' 2>/dev/null)"
  _st keybox_revoked expired
  echo "EXPIRED"
  [ "$NO_STATE" = "1" ] || ks_log "keybox_check: KEYBOX EXPIRED (serial $_serial) — fetch a fresh keybox"
  exit 1
elif [ "$_validity" = "not_yet_valid" ]; then
  _st keybox_checked "$(date '+%Y-%m-%d %H:%M' 2>/dev/null)"
  _st keybox_revoked not_yet_valid
  echo "NOT_YET_VALID"
  [ "$NO_STATE" = "1" ] || ks_log "keybox_check: KEYBOX NOT YET VALID (serial $_serial) — check device clock"
  exit 1
fi

# --- revocation list (cached) ----------------------------------------------
_fresh=0
if [ -s "$CACHE" ] && grep -q '"entries"' "$CACHE" 2>/dev/null; then
  _age=$(( $(date +%s 2>/dev/null || echo 0) - $(date -r "$CACHE" +%s 2>/dev/null || echo 0) ))
  [ "$_age" -ge 0 ] && [ "$_age" -lt "$CACHE_TTL" ] && _fresh=1
fi
if [ "$_fresh" = 0 ]; then
  if ks_fetch "$CACHE.tmp" "$GOOGLE_URL" && grep -q '"entries"' "$CACHE.tmp" 2>/dev/null; then
    mv -f "$CACHE.tmp" "$CACHE" 2>/dev/null
  else
    rm -f "$CACHE.tmp" 2>/dev/null
    [ -s "$CACHE" ] || { echo "UNKNOWN:no revocation list"; [ "$NO_STATE" = "1" ] || ks_log "keybox_check: revocation list unavailable"; exit 2; }
  fi
fi

# Google lists revoked serials as lowercase hex keys. Match our serial (and its
# zero-stripped form) as a JSON key.
_entry=""
for _s in "$_serial" "$(printf '%s' "$_serial" | sed 's/^0*//')"; do
  [ -n "$_s" ] || continue
  _entry=$(tr -d '\n\r' < "$CACHE" | grep -io "\"$_s\"[[:space:]]*:[[:space:]]*{[^}]*}" | head -1)
  [ -n "$_entry" ] && break
done

_st keybox_checked "$(date '+%Y-%m-%d %H:%M' 2>/dev/null)"
if [ -n "$_entry" ]; then
  _reason=$(printf '%s' "$_entry" | sed -n 's/.*"reason"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  [ -n "$_reason" ] || _reason=$(printf '%s' "$_entry" | sed -n 's/.*"status"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  [ -n "$_reason" ] || _reason="listed"
  _st keybox_revoked true
  echo "REVOKED:$_reason"
  [ "$NO_STATE" = "1" ] || ks_log "keybox_check: KEYBOX REVOKED (serial ${_serial}, $_reason) — fetch a fresh keybox"
  exit 1
fi
_st keybox_revoked false
echo "OK"
[ "$NO_STATE" = "1" ] || ks_log "keybox_check: keybox OK (serial $_serial valid, not revoked)"
exit 0
