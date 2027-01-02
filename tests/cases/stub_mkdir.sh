# The mkdir among the stubs is a link to the gnumkdir of the host: making the
# stubs leaves that file as it was. TUC_WORK is set apart too, make_stubs
# writes the overrides.sh of every device there.

test_make_stubs_leaves_the_gnumkdir_of_the_host_alone() {
  new_device 33
  mkdir -p "$TUC_ROOT/host" "$TUC_ROOT/work"
  printf '#!/bin/sh\necho "own gnumkdir"\n' >"$TUC_ROOT/host/gnumkdir"
  "$TUC_REAL_CHMOD" 700 "$TUC_ROOT/host/gnumkdir"
  out=$(
    TUC_WORK="$TUC_ROOT/work"
    TUC_STUBS="$TUC_WORK/stubs"
    PATH="$TUC_ROOT/host:$PATH"
    make_stubs 2>&1
  )
  assert_eq "$out" "" "output of make_stubs"
  assert_eq "$(ls -l "$TUC_ROOT/host/gnumkdir" | cut -c1-10)" "-rwx------" "mode of the host's gnumkdir"
  assert_eq "$("$TUC_ROOT/work/stubs/mkdir" 2>&1)" "own gnumkdir" "mkdir of the stubs"
}
