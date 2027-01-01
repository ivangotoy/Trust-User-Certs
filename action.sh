#!/system/bin/sh
# shellcheck shell=ash
#
# action.sh - the root manager's Action button (Magisk v28+, KernelSU,
# APatch): runs one Live Sync pass, then prints the module status it left
# (naming every certificate with a wrong file name and the name it needs, and
# every one that is not in the trust store or that an exclusion rule keeps
# out). It never runs Force Inject, so
# it cannot lift the bootloop guard. A failed sync also prints the first
# errors it logged, or that another sync was running or the log takes no line.
# Exit code: the sync's.

MODDIR="${0%/*}"
case "$MODDIR" in
  '' | "$0") MODDIR="/data/adb/modules/trust-user-certs" ;;
esac
# Absolute: a manager may run `cd <module dir> && sh ./action.sh`, and the
# service.sh started below is told apart from other processes (locks, the
# watcher) by the module path in its command line.
MODDIR=$(cd "$MODDIR" 2>/dev/null && pwd) || MODDIR="/data/adb/modules/trust-user-certs"
SVC="$MODDIR/service.sh"

# The lists below look into the store too. Without a way into the view of
# process 1 the sync says so.
. "$MODDIR/sh/common.sh"
enter_init_view "$MODDIR/action.sh" "$@"

# cn_of <file> - " (<common name>)" for a list line, or nothing (no CN, or
# no tool to read it). Only in the listing subshells, which source common.sh.
cn_of() { _cn=$(cert_cn "$1") && printf ' (%s)' "$_cn"; }

num() {
  case "$1" in
    '' | *[!0-9]*) echo 0 ;;
    *) echo "$1" ;;
  esac
}

st_ver="" st_sdk=0 st_mounted=0 st_store=0 st_users=0 st_trusted=0 st_excl=0
st_bad=0 st_cust=0 st_ctrusted=0 st_cexcl=0 st_cbad=0 st_blocked=0 st_fail=0
st_limit=3 st_watcher="" st_mode="" st_inject="" st_ok=0
NL='
'
# Lines of key=value; no here-document (its temp file needs a writable TMPDIR).
set -f
IFS=$NL

# The sync first, so the status below is the state this press left.
echo "Syncing..."
sy_rc="" sy_blocked=0 sy_busy=0 sy_nolog=0 sy_watcher=""
for l in $(sh "$SVC" --sync 2>/dev/null); do
  k=${l%%=*} v=${l#*=}
  case "$k" in
    rc) sy_rc=$v ;;
    blocked) sy_blocked=$v ;;
    busy) sy_busy=$v ;;
    nolog) sy_nolog=$v ;;
    watcher) sy_watcher=$v ;;
  esac
done
if [ "$sy_blocked" = 1 ]; then
  # The command too: plain Magisk has no WebUI with Reset Fail Counter.
  echo "Sync skipped - the bootloop guard is active. Reset Fail Counter or Force Inject (WebUI) lifts it, or as root:"
  printf '%s\n' "  sh $MODDIR/service.sh --reset-fail"
elif [ "$sy_rc" = 0 ]; then
  echo "Sync complete"
elif [ "$sy_busy" = 1 ]; then
  # From the sync's own answer: the log after its separator can hold another
  # sync's lines, as that sync held the lock all along.
  echo "Sync failed"
  echo "  Live sync skipped - another sync is still running"
  # The log the module writes to: common.sh's LOG_FILE (a subshell as below).
  (
    set +f
    unset IFS
    . "$MODDIR/sh/common.sh"
    printf '%s\n' "See $LOG_FILE"
  )
elif [ "$sy_nolog" = 1 ]; then
  # What the log has is about an earlier sync.
  echo "Sync failed"
  echo "  The log cannot be written (is /data full or read-only?)"
else
  echo "Sync failed"
  # The first errors this sync logged, without the timestamp: plain Magisk
  # has no WebUI to open the log with. Only those between its separator and
  # its "Live sync failed" line, both written while it held the sync lock: a
  # watcher sync logs before or after them. A subshell as for the wrong-name
  # listing below, for the two-word tool prefixes.
  (
    set +f
    unset IFS
    . "$MODDIR/sh/common.sh"
    [ -n "$CMD_AWK" ] && [ -f "$LOG_FILE" ] && $CMD_AWK '
      /^=== .* Manual sync ===$/ { n = 0; done = 0; next }
      done { next }
      /^\[ERROR\] [^ ]* [^ ]* Live sync failed \(rc=[0-9]+\)$/ { done = 1; next }
      /^\[ERROR\] / { if (n < 3) { sub(/^\[ERROR\] [^ ]* [^ ]* /, ""); e[++n] = $0 } }
      END { for (i = 1; i <= n; i++) print "  " e[i] }' "$LOG_FILE" 2>/dev/null
    printf '%s\n' "See $LOG_FILE"
  )
fi
case "$sy_watcher" in
  restarted) echo "Live Sync watcher restarted" ;;
  failed) echo "Live Sync watcher could not be started" ;;
esac

echo ""
for l in $(sh "$SVC" --status 2>/dev/null); do
  k=${l%%=*} v=${l#*=}
  case "$k" in
    VERSION) st_ver=$v ;;
    SDK) st_sdk=$(num "$v") ;;
    MOUNTED) st_mounted=$v ;;
    STORE_CERTS) st_store=$(num "$v") ;;
    USER_CERTS) st_users=$(num "$v") ;;
    USER_TRUSTED) st_trusted=$(num "$v") ;;
    USER_EXCLUDED) st_excl=$(num "$v") ;;
    USER_BADNAME) st_bad=$(num "$v") ;;
    CUSTOM_CERTS) st_cust=$(num "$v") ;;
    CUSTOM_TRUSTED) st_ctrusted=$(num "$v") ;;
    CUSTOM_EXCLUDED) st_cexcl=$(num "$v") ;;
    CUSTOM_BADNAME) st_cbad=$(num "$v") ;;
    BLOCKED) st_blocked=$v ;;
    INJECT_OK) st_inject=$v ;;
    FAIL) st_fail=$(num "$v") ;;
    FAIL_LIMIT) st_limit=$(num "$v") ;;
    WATCHER) st_watcher=$v ;;
    WATCH_MODE) st_mode=$v ;;
    rc) [ "$v" = 0 ] && st_ok=1 ;;
  esac
done

echo "TrustUserCerts ${st_ver:-?}"
if [ "$st_ok" != 1 ]; then
  echo "Status: unknown (service.sh --status did not answer)"
else
  want=$((st_users - st_excl))
  cwant=$((st_cust - st_cexcl))
  bad=$((st_bad + st_cbad))
  if [ "$st_blocked" = 1 ]; then
    state="BLOCKED - the bootloop guard is active"
  elif [ "$st_mounted" = 1 ] && [ "$st_store" -gt 0 ] &&
    [ "$st_trusted" -eq "$want" ] && [ "$st_ctrusted" -eq "$cwant" ]; then
    # Only a 0 is a failure: an older service.sh or stats file has no result.
    if [ "$st_inject" = 0 ]; then
      state="FAILED - the last sync or inject did not succeed"
    elif [ $((want + cwant)) -gt 0 ]; then state="WORKING"; else state="READY - no certificates installed"; fi
  elif [ "$st_mounted" = 1 ] && [ "$st_store" -gt 0 ]; then
    if [ "$bad" -gt 0 ]; then
      state="PARTIAL - $bad certificate(s) with a wrong file name"
    else
      state="PARTIAL - not every certificate is in the store"
    fi
  else
    state="NOT WORKING - the trust store is not overlaid"
  fi
  if [ "$st_sdk" -ge 34 ]; then store="apex"; else store="system"; fi
  echo "Status: $state"
  echo "Store: $st_store certificates ($store)"
  line="User certificates: $st_trusted/$want trusted"
  [ "$st_excl" -gt 0 ] && line="$line, $st_excl excluded by rule"
  echo "$line"
  if [ "$st_cust" -gt 0 ]; then
    line="Custom certificates: $st_ctrusted/$cwant trusted"
    [ "$st_cexcl" -gt 0 ] && line="$line, $st_cexcl excluded by rule"
    echo "$line"
  fi
  if [ "$bad" -gt 0 ]; then
    # Counted as in --status: in the store, not excluded by a rule, and a
    # name Android never looks up. A subshell with default word splitting
    # and globbing: the tool prefixes common.sh resolves can be two words
    # ("busybox od"), and the certificate dirs are globbed.
    (
      set +f
      unset IFS
      . "$MODDIR/sh/common.sh"
      . "$MODDIR/sh/inject.sh"
      store=$(trust_store_dir)
      echo "Wrong file name (Android ignores these files):"
      CERT_TOLD=""
      set --
      for f in "$CUSTOM_CERT_DIR"/* "$USER_CERT_DIR"/*; do
        [ -f "$f" ] && ! user_mark "$f" && cert_in "$f" "$store" || continue
        cert_is_excluded "$f" "$store" && continue
        cert_name_ok "$f"
        ok=$?
        [ "$ok" = 2 ] && continue # listed below
        if [ "$ok" = 0 ]; then
          cert_gap "$f" "$store" >/dev/null && set -- "$@" "$f"
          continue
        fi
        if [ "${f%/*}" = "$CUSTOM_CERT_DIR" ]; then src=custom; else src=user; fi
        h=$(cert_name_hash "$f")
        if [ -z "$h" ]; then
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): is not named <subject_hash_old>.0"
          continue
        fi
        cert_new_name "$f" "$h" "$store"
        if [ "$src" = custom ]; then
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): rename it to $CERT_NAME$CERT_NOTE"
        else
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): Android looks it up as $CERT_NAME"
        fi
      done
      # Last those where only the number is wrong: a file above can fill the
      # gap. The name has the hash, so this needs no tool to compute it.
      for f in "$@"; do
        if [ "${f%/*}" = "$CUSTOM_CERT_DIR" ]; then src=custom; else src=user; fi
        h=${f##*/}
        h=${h%.*}.$(cert_gap "$f" "$store")
        if ! cert_name_free "$f" "$h" "$store" || ! cert_tell "$f" "$h"; then
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): Android finds it once no number before it is missing"
        elif [ "$src" = custom ]; then
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): rename it to $h$CERT_NOTE"
        else
          printf '%s\n' "  $src ${f##*/}$(cn_of "$f"): Android looks it up as $h"
        fi
      done
    )
  fi
  missing=$((want - st_trusted - st_bad + cwant - st_ctrusted - st_cbad))
  if [ "$st_mounted" = 1 ] && [ "$st_store" -gt 0 ] && [ "$missing" -gt 0 ]; then
    # Counted as in --status: not excluded by a rule and not in the store
    # (another one can have its name there), or only a cut file is there. Same
    # subshell as for the wrong names.
    (
      set +f
      unset IFS
      . "$MODDIR/sh/common.sh"
      . "$MODDIR/sh/inject.sh"
      store=$(trust_store_dir)
      echo "Not in the trust store (apps do not trust these yet):"
      for f in "$CUSTOM_CERT_DIR"/* "$USER_CERT_DIR"/*; do
        [ -f "$f" ] && ! user_mark "$f" || continue
        why=""
        if cert_in "$f" "$store"; then
          cert_name_ok "$f"
          [ $? = 2 ] || continue
          why=": is no whole certificate"
        fi
        cert_is_excluded "$f" "$store" && continue
        if [ "${f%/*}" = "$CUSTOM_CERT_DIR" ]; then src=custom; else src=user; fi
        printf '%s\n' "  $src ${f##*/}$(cn_of "$f")$why"
      done
    )
  fi
  if [ $((st_excl + st_cexcl)) -gt 0 ]; then
    # Counted as in --status (cert_is_excluded). Same subshell as above.
    (
      set +f
      unset IFS
      . "$MODDIR/sh/common.sh"
      . "$MODDIR/sh/inject.sh"
      store=$(trust_store_dir)
      echo "Excluded by rule (kept out of the trust store):"
      for f in "$CUSTOM_CERT_DIR"/* "$USER_CERT_DIR"/*; do
        [ -f "$f" ] && ! user_mark "$f" || continue
        cert_is_excluded "$f" "$store" || continue
        if [ "${f%/*}" = "$CUSTOM_CERT_DIR" ]; then src=custom; else src=user; fi
        printf '%s\n' "  $src ${f##*/}$(cn_of "$f")"
      done
    )
  fi
  case "$st_watcher" in
    running) echo "Live Sync: running (${st_mode:-?})" ;;
    starting) echo "Live Sync: on, the watcher starts once the boot is complete" ;;
    dead) echo "Live Sync: on, but the watcher is not running" ;;
    *) echo "Live Sync: off" ;;
  esac
  echo "Fail counter: $st_fail/$st_limit"
fi

case "$sy_rc" in
  '' | *[!0-9]*) exit 1 ;;
esac
exit "$sy_rc"
