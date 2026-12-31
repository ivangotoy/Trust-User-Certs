# The config and the two rule files the installer writes. On a full disk a new
# file can be made, but no byte gets into it: such a file is empty, and it is
# not one the user wrote. The next install puts the defaults there, and an
# install that could not write them says so. All other content is the user's.

# dr_install [full] - one run of the installer in the fake root, with "full"
# on a disk without a free block. What the user of the root manager gets to
# read (ui_print, abort) goes to $TUC_ROOT/said. If $TUC_ROOT/at_start.sh
# exists, it runs once, at the first line of the installer.
#
# The full disk is a file size limit of 0: files are still made and emptied,
# every write into one fails, whatever command does it. That takes a shell that
# hands over a here-document without a file: mksh keeps each one in a file of
# its temporary folder, which is not on the full disk but falls under the limit
# too. Another shell runs the installer then; without one the row is skipped
# (status 1, as after a failed precondition).
dr_shell() {
  for _dr_sh in sh "busybox ash" dash bash; do
    command -v "${_dr_sh%% *}" >/dev/null 2>&1 || continue
    # shellcheck disable=SC2086 # a command and its argument
    [ "$($_dr_sh -c 'trap "" XFSZ; ulimit -f 0; cat <<EOF
text
EOF' 2>/dev/null)" = text ] && return 0
  done
  return 1
}

dr_install() {
  iu_customize || return 1
  _dr_new="$TUC_ROOT/data/adb/modules_update/trust-user-certs"
  rm -rf "$_dr_new"
  mkdir -p "$_dr_new/sh"
  "$TUC_REAL_CP" "$TUC_MOD"/*.sh "$TUC_MOD/module.prop" "$_dr_new/"
  "$TUC_REAL_CP" "$TUC_REPO"/sh/*.sh "$_dr_new/sh/"
  _dr_sh=sh
  if [ "${1:-}" = full ]; then
    dr_shell || return 1
    (trap '' XFSZ && ulimit -f 0 && echo x >"$TUC_ROOT/probe") 2>/dev/null
    [ -f "$TUC_ROOT/probe" ] && [ ! -s "$TUC_ROOT/probe" ] || { fail "precondition: the disk is not full"; return 1; }
  fi
  # Through a pipe: the limit is for files only.
  # shellcheck disable=SC2086 # a command and its argument
  $_dr_sh -c '
    ui_print() {
      printf "%s\n" "$1"
      if [ -f "$TUC_ROOT/at_start.sh" ]; then
        mv "$TUC_ROOT/at_start.sh" "$TUC_ROOT/started.sh"
        . "$TUC_ROOT/started.sh"
      fi
    }
    set_perm() { :; }
    set_perm_recursive() { :; }
    abort() { ui_print "$1"; rm -rf "$MODPATH"; exit 1; }
    MODPATH=$1
    [ "$3" != full ] || { trap "" XFSZ; ulimit -f 0; }
    . "$2"
  ' sh "$_dr_new" "$TUC_ROOT/customize.sh" "${1:-}" 2>/dev/null | cat >"$TUC_ROOT/said"
  return 0
}

# The texts the installer ships, byte for byte.
dr_default() { # dr_default <file name>
  case "$1" in
    config) printf 'LIVE_SYNC=1\nLOG_LEVEL=1\n' ;;
    exclude_hashes)
      printf '%s\n' '# One subject hash per line (the part before ".0"). Lines starting with # are ignored.' \
        '47ec1af8'
      ;;
    exclude_subjects)
      printf '%s\n' '# One grep basic regex per line (plain text matches as a substring), searched in the certificate body.' \
        '# Only user/custom certificates are scanned. Lines starting with # are ignored.' \
        'Guard Personal Intermediate'
      ;;
  esac
}

dr_is_default() { # dr_is_default <file name> <label>
  dr_default "$1" >"$TUC_ROOT/want"
  cmp -s "$TUC_ROOT/want" "$TUC_DATA/$1" ||
    fail "$2: $1 does not hold the default text but: $(cat "$TUC_DATA/$1" 2>&1)"
}

# dr_keep / dr_kept <label> - config and rules are the same bytes as before.
dr_keep() {
  rm -rf "$TUC_ROOT/kept"
  mkdir -p "$TUC_ROOT/kept"
  for _dr_f in config exclude_hashes exclude_subjects; do
    [ ! -f "$TUC_DATA/$_dr_f" ] || "$TUC_REAL_CP" "$TUC_DATA/$_dr_f" "$TUC_ROOT/kept/$_dr_f"
  done
}
dr_kept() {
  for _dr_f in "$TUC_ROOT"/kept/*; do
    cmp -s "$_dr_f" "$TUC_DATA/${_dr_f##*/}" ||
      fail "$1: ${_dr_f##*/} changed to: $(cat "$TUC_DATA/${_dr_f##*/}" 2>&1)"
  done
}

# dr_state <name> - a device before an install, see the names.
dr_state() {
  new_device 33
  case "$1" in
    nothing) rm -rf "$TUC_DATA"; return 0 ;;
  esac
  printf 'LIVE_SYNC=0\nLOG_LEVEL=2\n' >"$TUC_DATA/config"
  printf '# mine\n%s\n' "$OTHER_HASH" >"$TUC_DATA/exclude_hashes"
  printf 'My Proxy CA\n' >"$TUC_DATA/exclude_subjects"
  case "$1" in
    whole) ;;
    no_config) rm -f "$TUC_DATA/config" ;;
    no_hashes) rm -f "$TUC_DATA/exclude_hashes" ;;
    no_subjects) rm -f "$TUC_DATA/exclude_subjects" ;;
    no_level) printf 'LIVE_SYNC=0\n' >"$TUC_DATA/config" ;;
    no_switch) printf 'LOG_LEVEL=2\n' >"$TUC_DATA/config" ;;
    *) fail "unknown state $1" ;;
  esac
}

# dr_says_so <state> - the install on a full disk tells the user something the
# same install with free space does not. The words are free.
dr_says_so() {
  dr_state "$1"
  dr_install || return 1
  grep -q 'Install complete' "$TUC_ROOT/said" || { fail "$1: precondition: the install with free space ends"; return 1; }
  mv "$TUC_ROOT/said" "$TUC_WORK/said.free.$TUC_N"
  dr_state "$1"
  dr_install full || return 1
  grep -v -x -F -f "$TUC_WORK/said.free.$TUC_N" "$TUC_ROOT/said" | grep -q '[A-Za-z]' ||
    fail "$1: not a word about what could not be written: $(cat "$TUC_ROOT/said")"
}

# -- defaults lost on a full disk --

test_install_after_one_on_a_full_disk_puts_the_default_rules_there() {
  dr_state nothing
  dr_install full || return 0
  dr_install
  dr_is_default exclude_hashes "second install"
  dr_is_default exclude_subjects "second install"
}

# What the rules are for: the certificates they name stay out of the store.
test_default_rules_work_after_an_install_on_a_full_disk() {
  dr_state nothing
  dr_install full || return 0
  dr_install
  user_cert test-ca.pem 47ec1af8.0
  user_cert other-ca.pem "$OTHER_HASH.0"
  printf 'made-up body: Guard Personal Intermediate\n' >"$TUC_USER/0badcafe.0"
  run_mod post-fs-data.sh
  assert_file "$TUC_SYS/$OTHER_HASH.0" "a certificate no rule names"
  assert_no_file "$TUC_SYS/47ec1af8.0" "certificate of the hash rule"
  assert_no_file "$TUC_SYS/0badcafe.0" "certificate of the subject rule"
  assert_eq "$(run_mod service.sh --status | sed -n 's/^USER_EXCLUDED=//p')" 2 "USER_EXCLUDED"
}

test_default_rules_come_back_after_two_installs_on_a_full_disk() {
  dr_state nothing
  dr_install full || return 0
  dr_install full || return 0
  dr_install
  dr_is_default exclude_hashes "third install"
  dr_is_default exclude_subjects "third install"
}

# The phone was started and used between the two installs.
test_default_rules_come_back_after_a_boot_with_empty_ones() {
  dr_state nothing
  dr_install full || return 0
  run_mod post-fs-data.sh
  run_mod service.sh
  run_mod service.sh --config LOG_LEVEL 2 >/dev/null
  dr_install
  dr_is_default exclude_hashes "install after a boot"
  dr_is_default exclude_subjects "install after a boot"
  assert_eq "$(sed -n 's/^LOG_LEVEL=//p' "$TUC_DATA/config")" 2 "a level set between the installs"
}

# The user may have emptied it: the installer names the file it fills, and no
# file it leaves alone.
test_installer_names_the_empty_rule_file_it_fills() {
  for f in exclude_hashes exclude_subjects; do
    dr_state whole
    : >"$TUC_DATA/$f"
    dr_install
    assert_eq "$(grep -o 'exclude_[a-z]*' "$TUC_ROOT/said" | sort -u | tr '\n' ' ')" "$f " "named"
  done
  dr_state whole
  dr_install
  ! grep -q 'exclude_' "$TUC_ROOT/said" || fail "named without a need: $(grep 'exclude_' "$TUC_ROOT/said")"
}

# Each file for itself: the other one is the user's and stays.
test_empty_hash_rules_get_the_default_beside_own_subject_rules() {
  dr_state whole
  : >"$TUC_DATA/exclude_hashes"
  dr_keep
  rm -f "$TUC_ROOT/kept/exclude_hashes"
  dr_install
  dr_is_default exclude_hashes "empty before"
  dr_kept "beside empty hash rules"
}

test_empty_subject_rules_get_the_default_beside_own_hash_rules() {
  dr_state whole
  : >"$TUC_DATA/exclude_subjects"
  dr_keep
  rm -f "$TUC_ROOT/kept/exclude_subjects"
  dr_install
  dr_is_default exclude_subjects "empty before"
  dr_kept "beside empty subject rules"
}

# -- an install that could not write them says so --

test_first_install_on_a_full_disk_says_so() {
  dr_says_so nothing
}

test_install_that_cannot_write_the_config_says_so() {
  dr_says_so no_config
}

test_install_that_cannot_write_one_rule_file_says_so() {
  dr_says_so no_hashes
  dr_says_so no_subjects
}

test_install_that_cannot_add_a_missing_setting_says_so() {
  dr_says_so no_level
  dr_says_so no_switch
}

# dr_no_folder - the disk has no room for a new folder either: mkdir ends with
# 1, as the real one does, and nothing can be written below the missing one.
dr_no_folder() {
  mkdir -p "$TUC_ROOT/bin"
  cat >"$TUC_ROOT/bin/mkdir" <<'EOS'
#!/bin/sh
rc=0
for d in "$@"; do
  case "$d" in -*) continue ;; esac
  [ -d "$d" ] && continue
  echo "mkdir: can't create directory '$d': No space left on device" >&2
  rc=1
done
exit "$rc"
EOS
  "$TUC_REAL_CHMOD" 755 "$TUC_ROOT/bin/mkdir"
}

test_install_that_cannot_make_its_folder_says_so() {
  dr_state nothing
  dr_install || return 0
  mv "$TUC_ROOT/said" "$TUC_WORK/said.free.$TUC_N"
  dr_state nothing
  dr_no_folder
  # The new module folder is there before the disk is full.
  echo 'PATH="$TUC_ROOT/bin:$PATH"' >"$TUC_ROOT/at_start.sh"
  dr_install || return 0
  assert_no_file "$TUC_DATA" "precondition: the folder could not be made"
  grep -v -x -F -f "$TUC_WORK/said.free.$TUC_N" "$TUC_ROOT/said" | grep -q '[A-Za-z]' ||
    fail "not a word about it: $(cat "$TUC_ROOT/said")"
}

# -- what stays as it is --

test_install_after_one_without_a_folder_writes_the_defaults() {
  dr_state nothing
  dr_no_folder
  echo 'PATH="$TUC_ROOT/bin:$PATH"' >"$TUC_ROOT/at_start.sh"
  dr_install || return 0
  assert_no_file "$TUC_DATA" "precondition: the folder could not be made"
  dr_install
  for f in config exclude_hashes exclude_subjects; do dr_is_default "$f" "next install"; done
}

test_first_install_writes_the_default_texts_byte_for_byte() {
  dr_state nothing
  dr_install
  for f in config exclude_hashes exclude_subjects; do dr_is_default "$f" "first install"; done
  dr_install
  for f in config exclude_hashes exclude_subjects; do dr_is_default "$f" "installed again"; done
}

# One byte is enough to be the user's: no rule in a file is a choice too.
test_rules_without_a_rule_stay_as_the_user_left_them() {
  for text in '\n' '#' ' ' '\r\n' '# nothing here\n' '# a\n# b\n\n' '#47ec1af8\n#Guard Personal Intermediate\n'; do
    dr_state whole
    printf "$text" >"$TUC_DATA/exclude_hashes"
    printf "$text" >"$TUC_DATA/exclude_subjects"
    dr_keep
    dr_install
    dr_kept "only '$text'"
  done
}

# The shipped text without its rule, and with lines of the user's own.
test_changed_default_rules_stay_as_the_user_left_them() {
  for how in deleted added replaced no_newline windows; do
    dr_state whole
    for f in exclude_hashes exclude_subjects; do
      case "$f" in exclude_hashes) own="$OTHER_HASH" ;; *) own='My Proxy CA' ;; esac
      case "$how" in
        deleted) dr_default "$f" | grep '^#' ;;
        added) dr_default "$f"; echo "$own" ;;
        replaced) dr_default "$f" | grep '^#'; echo "$own" ;;
        no_newline) dr_default "$f"; printf '%s' "$own" ;;
        windows) dr_default "$f" | sed "s/\$/$(printf '\r')/" ;;
      esac >"$TUC_DATA/$f"
    done
    dr_keep
    dr_install
    dr_kept "$how"
    dr_install
    dr_kept "$how, installed again"
  done
}

# An older version shipped another first line in exclude_subjects.
test_default_rules_of_an_older_version_stay() {
  dr_state whole
  dr_default exclude_hashes >"$TUC_DATA/exclude_hashes"
  printf '%s\n' '# One substring per line, matched against the certificate body.' \
    '# Only user/custom certificates are scanned. Lines starting with # are ignored.' \
    'Guard Personal Intermediate' >"$TUC_DATA/exclude_subjects"
  dr_keep
  dr_install
  dr_kept "rules of an older version"
}

test_missing_rule_file_gets_the_default_and_the_other_one_stays() {
  dr_state no_hashes
  dr_keep
  dr_install
  dr_is_default exclude_hashes "missing before"
  dr_kept "hash rules missing"
  dr_state no_subjects
  dr_keep
  dr_install
  dr_is_default exclude_subjects "missing before"
  dr_kept "subject rules missing"
}

test_linked_rule_file_stays_a_link_to_the_same_rules() {
  dr_state whole
  mv "$TUC_DATA/exclude_hashes" "$TUC_ROOT/data/my_rules"
  ln -s "$TUC_ROOT/data/my_rules" "$TUC_DATA/exclude_hashes"
  dr_keep
  dr_install
  dr_kept "rules behind a link"
  [ -L "$TUC_DATA/exclude_hashes" ] || fail "the link is gone"
}

# The file behind the link was lost: the default goes there, not in place of
# the link.
test_empty_rule_file_behind_a_link_gets_the_default() {
  dr_state whole
  for f in exclude_hashes exclude_subjects; do
    : >"$TUC_ROOT/data/my_$f"
    rm -f "${TUC_DATA:?}/$f"
    ln -s "$TUC_ROOT/data/my_$f" "$TUC_DATA/$f"
  done
  dr_install
  for f in exclude_hashes exclude_subjects; do
    [ -L "$TUC_DATA/$f" ] || fail "$f: the link is gone"
    dr_default "$f" >"$TUC_ROOT/want"
    cmp -s "$TUC_ROOT/want" "$TUC_ROOT/data/my_$f" ||
      fail "$f: the file behind the link does not hold the default text but: $(cat "$TUC_ROOT/data/my_$f")"
  done
}

# Files of the user with names an installer could use for its own drafts.
test_files_beside_the_rules_do_not_take_their_place() {
  dr_state whole
  for f in exclude_hashes exclude_subjects; do
    for x in tmp new; do printf '# an old draft\n' >"$TUC_DATA/$f.$x"; done
  done
  dr_keep
  dr_install
  dr_kept "drafts beside the rules"
}

# The user saves rules in the moment the installer starts.
test_rules_saved_while_the_installer_starts_stay() {
  dr_state nothing
  mkdir -p "$TUC_DATA"
  : >"$TUC_DATA/exclude_hashes"
  cat >"$TUC_ROOT/at_start.sh" <<'EOS'
printf '# saved just now\n' >"$TUC_ROOT/data/adb/trust-user-certs/exclude_hashes"
printf 'My Proxy CA\n' >"$TUC_ROOT/data/adb/trust-user-certs/exclude_subjects"
EOS
  dr_install
  assert_eq "$(cat "$TUC_DATA/exclude_hashes")" "# saved just now" "hash rules"
  assert_eq "$(cat "$TUC_DATA/exclude_subjects")" "My Proxy CA" "subject rules"
}

# Rules written between an install on a full disk and the next one.
test_rules_written_after_an_install_on_a_full_disk_stay() {
  dr_state nothing
  dr_install full || return 0
  mkdir -p "$TUC_DATA"
  printf '# none\n' >"$TUC_DATA/exclude_hashes"
  printf 'My Proxy CA' >"$TUC_DATA/exclude_subjects"
  printf 'LIVE_SYNC=0\nLOG_LEVEL=0\n' >"$TUC_DATA/config"
  dr_keep
  dr_install
  dr_kept "written between the installs"
}

test_update_on_a_full_disk_leaves_config_and_rules_alone() {
  for s in whole no_level no_switch; do
    dr_state "$s"
    dr_keep
    dr_install full || return 0
    dr_kept "$s, full disk"
  done
}

# Nothing of the user's is missing: a full disk is no reason to refuse.
test_update_on_a_full_disk_with_nothing_to_write_installs() {
  dr_state whole
  dr_install full || return 0
  assert_grep 'Install complete' "$TUC_ROOT/said" "whole settings, full disk"
  assert_file "$TUC_ROOT/data/adb/modules_update/trust-user-certs/service.sh" "the new version"
}

test_existing_config_keeps_its_text() {
  for text in 'LIVE_SYNC=0\nLOG_LEVEL=0\n' 'LOG_LEVEL=2\nLIVE_SYNC=0' '# mine\nLIVE_SYNC=0\n\nLOG_LEVEL=2\nOTHER=x\n' \
    'LIVE_SYNC=\nLOG_LEVEL=\n' 'LIVE_SYNC=0\r\nLOG_LEVEL=2\r\n' 'LIVE_SYNC=1\nLIVE_SYNC=0\nLOG_LEVEL=9\n'; do
    dr_state whole
    printf "$text" >"$TUC_DATA/config"
    dr_keep
    dr_install
    dr_kept "config '$text'"
  done
}

# A key that is missing gets its default, the lines that are there stay first.
test_missing_setting_gets_its_default_and_the_other_stays() {
  dr_state no_level
  dr_install
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "LIVE_SYNC=0 LOG_LEVEL=1 " "no LOG_LEVEL"
  dr_state no_switch
  dr_install
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "LOG_LEVEL=2 LIVE_SYNC=1 " "no LIVE_SYNC"
  dr_state whole
  printf '# mine\n' >"$TUC_DATA/config"
  dr_install
  assert_eq "$(tr '\n' ' ' <"$TUC_DATA/config")" "# mine LIVE_SYNC=1 LOG_LEVEL=1 " "only a comment"
}

test_config_left_empty_by_a_full_disk_gets_the_defaults() {
  dr_state whole
  : >"$TUC_DATA/config"
  dr_install
  dr_is_default config "empty before"
  dr_state nothing
  dr_install full || return 0
  dr_install
  dr_is_default config "after an install on a full disk"
}

# No half-made file stays behind in the data folder.
test_installs_leave_only_known_files_behind() {
  dr_state nothing
  dr_install
  (cd "$TUC_DATA" && find . | LC_ALL=C sort) >"$TUC_WORK/names.$TUC_N"
  dr_state nothing
  dr_install full || return 0
  dr_install
  (cd "$TUC_DATA" && find . | LC_ALL=C sort) >"$TUC_ROOT/names"
  cmp -s "$TUC_WORK/names.$TUC_N" "$TUC_ROOT/names" ||
    fail "files after a full disk: $(tr '\n' ' ' <"$TUC_ROOT/names")"
}
