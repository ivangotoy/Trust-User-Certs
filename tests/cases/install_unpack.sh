# customize.sh behind the root manager's own steps: the package is built as
# .forgejo/module-ci.conf packs it and unpacked as Magisk, KernelSU and APatch
# do it (customize.sh alone, then everything but META-INF, the exit status of
# unzip not looked at), then customize.sh is sourced. A full disk leaves the
# file unzip was writing cut and all later ones missing. Rows return at once
# where zip or unzip is missing.

# iu_ready - tools, stand-ins and the package, made once for all rows.
iu_ready() {
  command -v zip >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1 || return 1
  IU="$TUC_WORK/install_unpack"
  IU_REAL_UNZIP=$(command -v unzip)
  IU_BEFORE=""
  IU_PACKAGE="$IU/module.zip"
  export IU IU_REAL_UNZIP
  [ -f "$IU/ready" ] && return 0
  rm -rf "$IU"
  mkdir -p "$IU/bin" "$IU/tree" "$IU/whole"
  # unzip: the real one. Once $TUC_ROOT/disk_full lists files ("<missing|
  # empty|half|cut> <path>"), unpacking below the fake /data leaves these
  # files that way and ends with 1, as busybox unzip does at a failed write.
  # Listing, testing, printing and unpacking elsewhere work: /dev is no disk.
  # An option the busybox of the root managers does not know (-Z) ends with 1.
  cat >"$IU/bin/unzip" <<'EOS'
#!/bin/sh
dest="$PWD" prev="" one=0
for a in "$@"; do
  case "$prev" in -d) dest="$a" ;; esac
  case "$a" in
    -d | -x) ;;
    -d*) dest="${a#-d}" ;;
    -*[!lnojpqtvxK]*) echo "unzip: unrecognized option: $a" >&2; exit 1 ;;
  esac
  case "$a" in
    -d*) ;;
    -*[lptv]*) exec "$IU_REAL_UNZIP" "$@" ;;
    customize.sh) one=1 ;;
  esac
  prev="$a"
done
case "$dest" in /*) ;; *) dest="$PWD/$dest" ;; esac
"$IU_REAL_UNZIP" "$@"
rc=$?
case "$dest/" in "$TUC_ROOT"/data/*) ;; *) exit "$rc" ;; esac
[ "$one" = 0 ] && [ -s "$TUC_ROOT/disk_full" ] || exit "$rc"
while read -r how f; do
  [ -f "$dest/$f" ] || continue
  n=$(wc -c <"$dest/$f")
  case "$how" in
    missing) rm -f "$dest/$f"; continue ;;
    empty) n=0 ;;
    half) n=$((n / 2)) ;;
    cut) n=$((n - 1)) ;;
  esac
  head -c "$n" "$dest/$f" >"$TUC_ROOT/cut_file"
  cat "$TUC_ROOT/cut_file" >"$dest/$f"
done <"$TUC_ROOT/disk_full"
echo "unzip: write: No space left on device" >&2
exit 1
EOS
  # df: a disk without a free block, in the form of busybox df.
  cat >"$IU/bin/df" <<'EOS'
#!/bin/sh
echo "Filesystem           1K-blocks      Used Available Use% Mounted on"
echo "/dev/block/dm-9       1000000   1000000         0 100% /data"
EOS
  # The busybox of a root manager: --list names inotifyd, applets run.
  cat >"$IU/busybox" <<'EOS'
#!/bin/sh
[ "$1" = --list ] && { printf 'inotifyd\nunzip\n'; exit 0; }
exec "$@"
EOS
  # install_module() of the installers, with their abort().
  cat >"$IU/installer.sh" <<'EOS'
ui_print() { echo "$1"; }
set_perm() { printf 'set_perm %s\n' "$*" >>"$TUC_CALLS"; }
set_perm_recursive() { printf 'set_perm_recursive %s\n' "$*" >>"$TUC_CALLS"; }
abort() {
  printf '%s\n' "$1" >>"$TUC_ROOT/abort_text"
  ui_print "$1"
  [ -n "$MODPATH" ] && rm -rf "$MODPATH"
  rm -rf "$TMPDIR"
  exit 1
}
ZIPFILE=$1
IU_CUSTOMIZE=$2
IU_LATER=$3
BOOTMODE=true
MODID=trust-user-certs
TMPDIR="$TUC_ROOT/dev/tmp"
MODPATH="$TUC_ROOT/data/adb/modules_update/$MODID"
rm -rf "$TMPDIR"
mkdir -p "$TMPDIR"
cd "$TMPDIR" || exit 3
rm -rf "$MODPATH"
mkdir -p "$MODPATH"
unzip -o "$ZIPFILE" customize.sh -d "$MODPATH" >&2
if ! grep -q '^SKIPUNZIP=1$' "$MODPATH/customize.sh" 2>/dev/null; then
  unzip -o "$ZIPFILE" -x 'META-INF/*' -d "$MODPATH" >&2
  set_perm_recursive "$MODPATH" 0 0 0755 0644
fi
eval "$IU_LATER"
iu_state() { printf '%s\n' "$-" "${ZIPFILE-unset}" "$MODPATH" "$TMPDIR" "$MODID" "$BOOTMODE" "$PWD" "$(umask)" "[$IFS]"; }
iu_state >"$TUC_ROOT/state_before"
. "$IU_CUSTOMIZE"
iu_state >"$TUC_ROOT/state_after"
: >"$TUC_ROOT/data/adb/modules/$MODID/update"
cat "$MODPATH/module.prop" >"$TUC_ROOT/data/adb/modules/$MODID/module.prop"
rm -f "$MODPATH/customize.sh"
cd /
rm -rf "$TMPDIR"
ui_print "- Done"
EOS
  "$TUC_REAL_CHMOD" 755 "$IU/bin/unzip" "$IU/bin/df" "$IU/busybox"
  # build() of the release job in a copy of the tree, without the test run in it.
  for _iu_f in "$TUC_REPO"/* "$TUC_REPO/.forgejo"; do "$TUC_REAL_CP" -R "$_iu_f" "$IU/tree/"; done
  {
    echo 'WORK=$1 OUT=$2'
    echo 'log() { :; }'
    echo 'die() { echo "$*" >&2; exit 1; }'
    echo 'sh() { case "$1" in tests/run.sh | */tests/run.sh) return 0 ;; esac; command sh "$@"; }'
    sed -n '/^pack_paths() {/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'cd "$WORK" && . ./.forgejo/module-ci.conf && build'
  } >"$IU/build.sh"
  _iu_sh="sh"
  command -v bash >/dev/null 2>&1 && _iu_sh="bash"
  if ! TUC_CALLS=/dev/null "$_iu_sh" "$IU/build.sh" "$IU/tree" "$IU" >"$IU/build.out" 2>&1 || [ ! -s "$IU/module.zip" ]; then
    fail "the package could not be built: $(cat "$IU/build.out")"
    return 0
  fi
  "$IU_REAL_UNZIP" -o "$IU/module.zip" -x 'META-INF/*' -d "$IU/whole" >/dev/null 2>&1
  # The files in the order of the package, as unzip writes them.
  "$IU_REAL_UNZIP" -l "$IU/module.zip" | sed -n 's/^ *[0-9][0-9]* .*[0-9][0-9]:[0-9][0-9]  *//p' |
    "$TUC_REAL_GREP" -v -e '/$' -e '^META-INF/' >"$IU/files"
  [ "$(LC_ALL=C sort "$IU/files")" = "$(cd "$IU/whole" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)" ] ||
    { fail "list of the package: $(cat "$IU/files")"; return 0; }
  : >"$IU/ready"
}

# iu_device - a phone with an older version installed and in use: its own
# settings (LOG_LEVEL not known to it), rules, certificate, counters, a held
# lock and a mounted staging dir.
iu_device() {
  new_device 33
  sed 's/^version=.*/version=v5.0/' "$TUC_REPO/module.prop" >"$TUC_MOD/module.prop"
  mkdir -p "$TUC_DATA/certs" "$TUC_DATA/logs" "$TUC_DATA/locks/sync.lock" "$TUC_DATA/locks/watch.lock" "$TUC_ROOT/mnt/tuc_stage"
  printf 'LIVE_SYNC=0\n' >"$TUC_DATA/config"
  printf '# mine\n%s\n' "$OTHER_HASH" >"$TUC_DATA/exclude_hashes"
  printf 'My Proxy CA\n' >"$TUC_DATA/exclude_subjects"
  "$TUC_REAL_CP" "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/$TEST_HASH.0"
  printf 'LIVESYNC_PID=%s\nLIVESYNC_STATUS=running\nLIVESYNC_MODE=events\nLIVESYNCS=7\nLAST_SYNC=1700000000\nLAST_INJECT=1700000000\nINJECT_OK=1\nBLOCKED=1\n' "$$" >"$TUC_DATA/stats"
  echo 2 >"$TUC_DATA/boot_fail_count"
  : >"$TUC_DATA/blocked"
  echo "$$" >"$TUC_DATA/locks/sync.lock/pid"
  echo "$$" >"$TUC_DATA/locks/watch.lock/pid"
  echo "[INFO] an old line" >"$TUC_DATA/logs/service.log"
  mount -t tmpfs tmpfs "$TUC_ROOT/mnt/tuc_stage"
  echo staged >"$TUC_ROOT/mnt/tuc_stage/$TEST_HASH.0"
  : >"$TUC_CALLS"
}

# iu_snapshot - everything of the installed version: modes and contents.
iu_snapshot() {
  (
    cd "$TUC_ROOT" || exit 1
    find data mnt mounts -path data/adb/modules_update -prune -o -exec stat -c '%a %u:%g %n' {} + | LC_ALL=C sort
    find data mnt mounts -path data/adb/modules_update -prune -o -type f -exec cksum {} + | LC_ALL=C sort
  )
}

# iu_customize - customize.sh with every device path in the fake root.
iu_customize() {
  sed -e "s|/data/|$TUC_ROOT/data/|g" -e "s|/mnt/|$TUC_ROOT/mnt/|g" -e "s|/proc/mounts|$TUC_MOUNTS|g" \
    "$TUC_REPO/customize.sh" >"$TUC_ROOT/customize.sh"
  # Refuse to run with any device path left outside the fake root.
  if grep -n -E '(^|[^A-Za-z0-9_.-])/(data|mnt|system|apex|sbin)(/|"|$)' "$TUC_ROOT/customize.sh" | grep -v '^[0-9]*: *#'; then
    fail "customize.sh copy still holds a device path"
    return 1
  fi
}

# iu_install [damage line...] - one run of the installer; the lines say how a
# full disk leaves the files. $IU_BEFORE runs in the installer between
# unpacking and customize.sh. Sets IU_RC and IU_NEW, writes installer.out.
iu_install() {
  IU_OUT="$TUC_ROOT/installer.out"
  IU_NEW="$TUC_ROOT/data/adb/modules_update/trust-user-certs"
  rm -f "$TUC_ROOT/abort_text" "$TUC_ROOT/disk_full" "$TUC_ROOT/state_before" "$TUC_ROOT/state_after"
  [ $# -eq 0 ] || printf '%s\n' "$@" >"$TUC_ROOT/disk_full"
  [ -f "$TUC_ROOT/customize.sh" ] || iu_customize || { IU_RC=99; return 1; }
  PATH="$IU/bin:$PATH" sh "$IU/installer.sh" "$IU_PACKAGE" "$TUC_ROOT/customize.sh" "$IU_BEFORE" \
    >"$IU_OUT" 2>"$TUC_ROOT/installer.err" </dev/null
  IU_RC=$?
}

# For $IU_BEFORE: no new file can be made below /data any more, except in the
# installed module (as root the modes stop nothing). iu_room takes it back.
IU_NO_ROOM='find "$TUC_ROOT/data" -path "$TUC_ROOT/data/adb/modules" -prune -o -type d -exec "$TUC_REAL_CHMOD" 555 {} +'
iu_room() { find "$TUC_ROOT/data" -type d -exec "$TUC_REAL_CHMOD" 755 {} +; }

# What each root manager tells the scripts about itself.
IU_MAGISK='export MAGISK_VER=30.7 MAGISK_VER_CODE=30700'
IU_KSU='export KSU=true KSU_VER=v3.0.0 KSU_VER_CODE=32000 KSU_KERNEL_VER_CODE=32000 MAGISK_VER=25.2 MAGISK_VER_CODE=25200'
IU_AP='export APATCH=true APATCH_VER=11000 APATCH_VER_CODE=11000 MAGISK_VER=30.0 MAGISK_VER_CODE=30000'

# iu_damage <how> <n> - the damage lines of a disk that fills up at the
# n-th file of the package: that one is <how>, all later ones are missing.
iu_damage() {
  sed -n -e "$2s/^/$1 /p" -e "$2,\$!d" -e "$2d" -e 's/^/missing /p' "$IU/files" | grep -v ' customize\.sh$'
}

iu_refused() { # iu_refused <label>
  [ "$IU_RC" -ne 0 ] || fail "$1: the installer went on"
  grep -q '[A-Za-z]' "$TUC_ROOT/abort_text" 2>/dev/null || fail "$1: not stopped through abort with a text"
  assert_no_grep "Install complete" "$IU_OUT" "$1"
}

iu_installed() { # iu_installed <label>
  assert_no_file "$TUC_ROOT/abort_text" "$1: refused"
  assert_eq "$IU_RC" 0 "$1: exit status"
  assert_grep '^- Install complete\. Reboot to apply\.$' "$IU_OUT" "$1"
  assert_eq "$(tail -n 1 "$IU_OUT")" "- Done" "$1: the installer reached its end"
}

# iu_expected <config line> <Live Sync line> - the whole output of an install.
iu_expected() {
  cat <<EOS
 
****************************
   TrustUserCerts $(sed -n 's/^version=//p' "$IU/whole/module.prop")
   Android 7 - 16
   Magisk / KSU / APatch
****************************
 
- Creating data directories...
- $1
- Live Sync: $2
 
- Custom certificates go in:
  $TUC_DATA/certs
- Install complete. Reboot to apply.
- Done
EOS
}

# -- an update that was unpacked in part --

test_partly_unpacked_update_is_refused() {
  iu_ready || return 0
  iu_device
  n=$(wc -l <"$IU/files")
  for i in 1 2 $((n / 2)) "$n"; do
    iu_damage half "$i" >"$TUC_ROOT/lines"
    [ -s "$TUC_ROOT/lines" ] || continue
    iu_install "$(cat "$TUC_ROOT/lines")"
    iu_refused "disk full at file $i of $n"
  done
}

test_update_with_one_missing_file_is_refused() {
  iu_ready || return 0
  iu_device
  while read -r f; do
    [ "$f" = customize.sh ] && continue
    iu_install "missing $f"
    iu_refused "$f missing"
  done <"$IU/files"
}

# The last byte is enough, and an empty file is no file.
test_update_with_one_cut_file_is_refused() {
  iu_ready || return 0
  iu_device
  while read -r f; do
    [ "$f" = customize.sh ] && continue
    [ -f "$TUC_REPO/$f" ] || continue
    iu_install "cut $f"
    iu_refused "$f without its last byte"
  done <"$IU/files"
  for f in sh/common.sh module.prop; do
    iu_install "empty $f"
    iu_refused "$f empty"
  done
}

# KernelSU and APatch unpack a second time with the same unzip, over the files
# of their own unpacking, and do not look at its exit status either.
test_partly_unpacked_update_is_refused_on_each_root_manager() {
  iu_ready || return 0
  iu_device
  for m in "$IU_MAGISK" "$IU_KSU" "$IU_AP"; do
    IU_BEFORE="$m"
    iu_install "half sh/common.sh" "missing service.sh"
    iu_refused "$m"
  done
}

# The full disk takes no list or copy for the check either: a check that
# keeps one there must not take the empty one for a whole module.
test_partly_unpacked_update_is_refused_with_no_room_for_a_new_file() {
  iu_ready || return 0
  iu_device
  IU_BEFORE="$IU_NO_ROOM"
  iu_install "half sh/common.sh" "missing service.sh"
  iu_room
  iu_refused "no room for a new file"
}

# Files the root manager adds do not make up for a missing one.
test_extra_files_do_not_hide_a_missing_one() {
  iu_ready || return 0
  iu_device
  IU_BEFORE='cp "$MODPATH/service.sh" "$MODPATH/extra.sh"; : >"$MODPATH/update"; mkdir -p "$MODPATH/META-INF"; : >"$MODPATH/META-INF/uninstall.sh"'
  iu_install "missing uninstall.sh"
  iu_refused "uninstall.sh missing, others added"
}

test_partly_unpacked_update_from_a_path_with_blanks_is_refused() {
  iu_ready || return 0
  iu_device
  mkdir -p "$TUC_ROOT/my files"
  "$TUC_REAL_CP" "$IU_PACKAGE" "$TUC_ROOT/my files/module (1).zip"
  IU_PACKAGE="$TUC_ROOT/my files/module (1).zip"
  iu_install "missing sh/inject.sh"
  iu_refused "package name with blanks"
}

# The installed version and all it keeps: module files, stats, fail counter,
# marker, locks, settings, modes, the mounted staging dir.
test_refused_update_changes_nothing_of_the_installed_version() {
  iu_ready || return 0
  iu_device
  iu_snapshot >"$TUC_ROOT/before"
  assert_grep 'boot_fail_count$' "$TUC_ROOT/before" "precondition: snapshot"
  iu_damage half 2 >"$TUC_ROOT/lines"
  iu_install "$(cat "$TUC_ROOT/lines")"
  iu_refused "disk full"
  iu_snapshot >"$TUC_ROOT/after"
  cmp -s "$TUC_ROOT/before" "$TUC_ROOT/after" || fail "changed: $(diff "$TUC_ROOT/before" "$TUC_ROOT/after" 2>&1 | grep '^[-+<>]' | head -n 12)"
  assert_no_grep '^umount ' "$TUC_CALLS" "the staging dir was unmounted"
}

# A refused first install leaves no settings behind either.
test_refused_first_install_leaves_no_data() {
  iu_ready || return 0
  new_device 33
  rm -rf "$TUC_DATA"
  iu_install "missing service.sh"
  iu_refused "first install"
  assert_no_file "$TUC_DATA" "data dir made by a refused install"
}

test_update_works_once_there_is_room_again() {
  iu_ready || return 0
  iu_device
  iu_install "half sh/common.sh" "missing service.sh"
  iu_refused "first try"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 2 "fail counter after the refused try"
  iu_install
  iu_installed "second try"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "fail counter after the install"
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "LIVE_SYNC=0 LOG_LEVEL=1 " "config"
}

# -- what stays as it is --

# iu_whole_module <label> - the new module dir holds the package, nothing else.
iu_whole_module() {
  while read -r f; do
    [ "$f" = customize.sh ] && continue
    [ -f "$TUC_REPO/$f" ] || continue
    cmp -s "$IU/whole/$f" "$IU_NEW/$f" || fail "$1: $f is not the one of the package"
  done <"$IU/files"
  (cd "$IU_NEW" && find . -type f | sed 's|^\./||') >"$TUC_ROOT/new_files"
  _iu_more=$(grep -v -x -F -f "$IU/files" "$TUC_ROOT/new_files" | tr '\n' ' ')
  assert_eq "$_iu_more" "${2:-}" "$1: files that are not in the package"
}

test_whole_update_installs_with_the_same_output() {
  iu_ready || return 0
  iu_device
  iu_install
  iu_installed "update"
  iu_expected "Keeping existing configuration" "busybox inotifyd not found, will poll every 30s" >"$TUC_ROOT/want"
  cmp -s "$TUC_ROOT/want" "$IU_OUT" || fail "output: $(cat "$IU_OUT")"
  iu_whole_module "update"
  assert_grep "^set_perm $IU_NEW/service.sh 0 0 0755$" "$TUC_CALLS" "mode of service.sh"
  assert_grep "^set_perm $IU_NEW/post-fs-data.sh 0 0 0755$" "$TUC_CALLS" "mode of post-fs-data.sh"
}

test_whole_first_install_with_the_same_output() {
  iu_ready || return 0
  new_device 33
  rm -rf "$TUC_DATA"
  iu_install
  iu_installed "first install"
  iu_expected "Writing default configuration" "busybox inotifyd not found, will poll every 30s" >"$TUC_ROOT/want"
  cmp -s "$TUC_ROOT/want" "$IU_OUT" || fail "output: $(cat "$IU_OUT")"
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "LIVE_SYNC=1 LOG_LEVEL=1 " "config"
}

# Each root manager with its own busybox and with what it may leave in the new
# module dir: META-INF and customize.sh of an own unpacking before, marks.
test_whole_update_installs_on_each_root_manager() {
  iu_ready || return 0
  for m in magisk/busybox ksu/bin/busybox ap/bin/busybox; do
    iu_device
    mkdir -p "$TUC_ROOT/data/adb/${m%/*}"
    "$TUC_REAL_CP" "$IU/busybox" "$TUC_ROOT/data/adb/$m"
    "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/data/adb/$m"
    more=""
    case "$m" in
      magisk/*) IU_BEFORE="$IU_MAGISK" ;;
      ksu/*) IU_BEFORE="$IU_KSU; "'"$IU_REAL_UNZIP" -o "$ZIPFILE" -d "$MODPATH" >/dev/null; rm -f "$MODPATH/META-INF/com/google/android/updater-script"; : >"$MODPATH/disable"' ;;
      ap/*)
        IU_BEFORE="$IU_AP; "'mkdir -p "$MODPATH/system"; : >"$MODPATH/system/placeholder"; : >"$MODPATH/skip_mount"'
        more="skip_mount "
        ;;
    esac
    iu_install
    iu_installed "$m"
    iu_expected "Keeping existing configuration" "event-driven (busybox inotifyd)" >"$TUC_ROOT/want"
    cmp -s "$TUC_ROOT/want" "$IU_OUT" || fail "$m: output: $(cat "$IU_OUT")"
    case "$m" in ksu/*) rm -rf "$IU_NEW/META-INF" "$IU_NEW/disable" ;; esac
    iu_whole_module "$m" "$more"
  done
}

# Data of an older version: settings, rules and certificates stay (a missing
# key gets its default); fail counter, marker, locks and staging dir start fresh
# at once, the counts of the syncs at the next boot.
test_whole_update_keeps_settings_and_resets_the_runtime_state() {
  iu_ready || return 0
  iu_device
  iu_install
  iu_installed "update"
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "LIVE_SYNC=0 LOG_LEVEL=1 " "config"
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/exclude_hashes")" "# mine $OTHER_HASH " "exclude_hashes"
  assert_eq "$(cat "$TUC_DATA/exclude_subjects")" "My Proxy CA" "exclude_subjects"
  cmp -s "$TUC_REPO/tests/fixtures/test-ca.pem" "$TUC_DATA/certs/$TEST_HASH.0" || fail "custom certificate changed or gone"
  assert_eq "$(cat "$TUC_DATA/boot_fail_count")" 0 "fail counter"
  assert_no_file "$TUC_DATA/blocked" "marker"
  assert_eq "$(stat_of BLOCKED)" 0 "BLOCKED"
  assert_no_file "$TUC_DATA/locks/sync.lock" "old lock"
  assert_no_file "$TUC_ROOT/mnt/tuc_stage" "staging dir"
  assert_grep '^umount ' "$TUC_CALLS" "staging dir unmounted first"
  # The counts belong to the old version until the reboot (last_result.sh).
  run_mod post-fs-data.sh
  assert_eq "$(for k in LIVESYNC_PID LIVESYNC_STATUS LIVESYNC_MODE LIVESYNCS LAST_SYNC BLOCKED; do printf '%s=%s ' "$k" "$(stat_of "$k")"; done)" \
    "LIVESYNC_PID=0 LIVESYNC_STATUS=stopped LIVESYNC_MODE= LIVESYNCS=0 LAST_SYNC=0 BLOCKED=0 " "stats at the next boot"
}

# customize.sh runs inside the installer's shell, which goes on after it: no
# option, variable or folder of that shell may change.
test_installer_shell_goes_on_unchanged() {
  iu_ready || return 0
  iu_device
  IU_BEFORE='false'
  iu_install
  iu_installed "update"
  assert_file "$TUC_ROOT/state_after" "state of the shell"
  cmp -s "$TUC_ROOT/state_before" "$TUC_ROOT/state_after" ||
    fail "shell before: $(cat "$TUC_ROOT/state_before") after: $(cat "$TUC_ROOT/state_after")"
}

# No free block is left, not even for a new file, but every file was unpacked
# whole.
test_whole_update_on_a_full_disk_is_not_refused() {
  iu_ready || return 0
  iu_device
  IU_BEFORE='echo "half sh/common.sh" >"$TUC_ROOT/disk_full"; '"$IU_NO_ROOM"
  iu_install
  iu_room
  iu_installed "full disk, whole package"
  iu_whole_module "full disk, whole package"
}

test_install_without_a_readable_package_is_not_refused() {
  iu_ready || return 0
  iu_device
  echo "no package" >"$TUC_ROOT/text.zip"
  "$TUC_REAL_CP" "$IU_PACKAGE" "$TUC_ROOT/closed.zip"
  "$TUC_REAL_CHMOD" 000 "$TUC_ROOT/closed.zip"
  for c in 'unset ZIPFILE' 'ZIPFILE=""' 'ZIPFILE="$TUC_ROOT/gone.zip"' 'ZIPFILE="$TUC_ROOT/closed.zip"' 'ZIPFILE="$TUC_ROOT/text.zip"'; do
    IU_BEFORE="$c"
    iu_install
    iu_installed "$c"
  done
}

test_whole_update_from_a_path_with_blanks_installs() {
  iu_ready || return 0
  iu_device
  mkdir -p "$TUC_ROOT/my files"
  "$TUC_REAL_CP" "$IU_PACKAGE" "$TUC_ROOT/my files/module (1).zip"
  IU_PACKAGE="$TUC_ROOT/my files/module (1).zip"
  iu_install
  iu_installed "package name with blanks"
}

# The release job writes its own version, versionCode and updateJson into the
# built package: the real statement, cut from .forgejo/module-ci.sh.
test_package_of_the_release_job_installs() {
  iu_ready || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  iu_device
  sed -n '/^import hashlib, sys, zipfile$/,/^PY$/p' "$TUC_REPO/.forgejo/module-ci.sh" | sed '$d' >"$TUC_ROOT/release.py"
  python3 -I "$TUC_ROOT/release.py" "$IU_PACKAGE" "$TUC_ROOT/release.zip" v9.8-ci765 4321 https://forge.invalid/update.json ||
    fail "release statement"
  assert_file "$TUC_ROOT/release.zip" "release package"
  IU_PACKAGE="$TUC_ROOT/release.zip"
  iu_install
  iu_installed "release package"
  assert_grep '^   TrustUserCerts v9.8-ci765$' "$IU_OUT" "version in the output"
  assert_grep '^versionCode=4321$' "$IU_NEW/module.prop" "module.prop of the package"
  cmp -s "$TUC_REPO/module.prop" "$IU_NEW/module.prop" && fail "precondition: module.prop differs from the repository"
  return 0
}
