# tests/release-ci.sh - the release CI checks of tests/run.sh: real statements of
# .forgejo/module-ci.sh and .forgejo/workflows/module-release.yml, cut out by their anchor lines
# and run against stubs and local fixture repos (nothing is fetched or published).
# Sourced by tests/run.sh (not run on its own): it uses run.sh's ok/ko/skip, ASH_ONLY,
# TUC_REPO and TUC_WORK. Most checks are host-only (bash, python3, git) and skip on the
# --ash-only leg.

# -- release cleanup (module-ci.sh release): delete only a release the forge still reports as a draft.
# The publish PATCH may be applied by the forge while its reply is lost; deleting on "PUBLISHED != 1"
# alone then removes a published release. Real: log/die/jget/api/cleanup and the publish statements
# (REQ= .. PUBLISHED=1) cut from .forgejo/module-ci.sh; stubbed: curl (fake forge at https://forge.invalid).
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  RW="$TUC_WORK"/release-cleanup; mkdir -p "$RW/bin"
  {
    echo 'set -euo pipefail'
    echo 'API=https://forge.invalid/api/v1/repos/example/mod RELEASE_ID=7 PUBLISHED=0 SRC_SHA=0123456789abcdef0123456789abcdef01234567'
    echo 'DRAFT_REQUESTED=0 TAG=v9.9-ci7 REQ={}'
    echo 'AUTH_DIR=$(mktemp -d) AUTH_H=$AUTH_DIR/header; : > "$AUTH_H"'
    sed -n '/^log() {/p; /^die() {/p; /^jget() {/,/^print(d)/p; /^api() {/,/^}/p; /^cleanup() {/,/^}/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'trap cleanup EXIT'
    echo 'if [ "$1" = create ]; then RELEASE_ID=""'
    sed -n '/^DRAFT_REQUESTED=1$/,/^RELEASE_ID="\$(api POST \/releases /p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'elif [ "$1" = publish ]; then'
    sed -n '/^REQ="\$(python3 -I -c .import json,sys;print(json.dumps({"draft":False/,/^PUBLISHED=1$/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'else die "upload failed"; fi'
  } > "$RW/rel.sh"
  # fake curl: logs "METHOD URL"; POST exits $POST_RC, PATCH $PATCH_RC; GET of the release answers draft=$DRAFT or fails (DRAFT=fail)
  cat > "$RW/bin/curl" <<EOF
#!/bin/sh
m=GET; p=; for a in "\$@"; do [ "\$p" = -X ] && m=\$a; p=\$a; u=\$a; done
echo "\$m \$u" >> "$RW/calls"
case "\$m" in
  POST) exit "\${POST_RC:-0}" ;;
  PATCH) exit "\${PATCH_RC:-0}" ;;
  GET) [ "\$DRAFT" = fail ] && exit 22; printf '{"id": 7, "draft": %s}' "\$DRAFT" ;;
esac
EOF
  chmod 755 "$RW/bin/curl"
  rel() { rel_mode=$1; shift; : > "$RW/calls"; env PATH="$RW/bin:$PATH" TMPDIR="$RW" "$@" bash "$RW/rel.sh" "$rel_mode" > "$RW/err" 2>&1; }
  if ! grep -q '^PUBLISHED=1$' "$RW/rel.sh" || ! grep -q '^cleanup() {' "$RW/rel.sh" || ! grep -q '^api() {' "$RW/rel.sh"; then
    ko "release cleanup: cleanup()/api()/publish statements not found in module-ci.sh"
  else
    rel publish PATCH_RC=28 DRAFT=false; rc=$?
    if [ "$rc" -ne 0 ] && grep -q '^PATCH ' "$RW/calls" && ! grep -q '^DELETE ' "$RW/calls"; then
      ok "release cleanup: failed PATCH, forge reports published: release kept, job fails"
    else ko "release cleanup: failed PATCH, published (rc=$rc): $(tr '\n' ';' < "$RW/calls")"; fi
    rel upload DRAFT=true; rc=$?
    if [ "$rc" -ne 0 ] && grep -qx 'DELETE https://forge.invalid/api/v1/repos/example/mod/releases/7' "$RW/calls"; then
      ok "release cleanup: failure before publish deletes the draft"
    else ko "release cleanup: draft not deleted (rc=$rc): $(tr '\n' ';' < "$RW/calls")"; fi
    rel publish PATCH_RC=28 DRAFT=fail; rc=$?
    if [ "$rc" -ne 0 ] && ! grep -q '^DELETE ' "$RW/calls" && grep -q 'release 7' "$RW/err"; then
      ok "release cleanup: unreadable state: nothing deleted, release id logged"
    else ko "release cleanup: unreadable state (rc=$rc): $(tr '\n' ';' < "$RW/calls")"; fi
    rel publish DRAFT=false; rc=$?
    if [ "$rc" -eq 0 ] && ! grep -q '^DELETE ' "$RW/calls"; then
      ok "release cleanup: good publish deletes nothing, exit 0"
    else ko "release cleanup: good publish (rc=$rc): $(tr '\n' ';' < "$RW/calls")"; fi
    rel create POST_RC=28 DRAFT=true; rc=$?
    if [ "$rc" -ne 0 ] && grep -q '^POST ' "$RW/calls" && ! grep -q '^DELETE ' "$RW/calls" \
      && grep -q 'the draft request for v9.9-ci7 failed or its reply was lost' "$RW/err" && ! grep -q 'unbound variable' "$RW/err"; then
      ok "release cleanup: failed or unanswered draft request: tag logged for a check by hand"
    else ko "release cleanup: lost draft reply (rc=$rc): $(tr '\n' ';' < "$RW/err")"; fi
  fi
else
  skip "release cleanup (host-only: needs bash and python3)"
fi

# -- release versionCode (module-ci.sh release): never at or below what is already offered, i.e. the
# update.json at the release clone's main tip and the highest versionCode of the published releases.
# Real: log/die/api, the auth header file, feed_vc/release_vc and the statements from VC= to the floor
# check, cut from .forgejo/module-ci.sh; run in fixture repos; stubbed: curl (fake forge). The stub
# answers only a request that carries the token header, and logs its argv to check the token never
# appears there.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v git >/dev/null 2>&1; then
  VW="$TUC_WORK"/release-vc; mkdir -p "$VW/bin"
  {
    echo 'set -euo pipefail'
    echo 'API=https://forge.invalid/api/v1/repos/example/mod AUTH_DIR=$(mktemp -d)'
    echo 'BUILT_VC=4 VERSION_CODE_OFFSET=3 VERSION_CODE_FLOOR=0 UPDATE_JSON_PATH=.forgejo/update.json'
    sed -n '/^log() {/p; /^die() {/p; /^AUTH_H=/p; /^(umask 077; printf .Authorization: token/p; /^api() {/,/^}/p
      /^feed_vc() {/,/^print(v)/p; /^release_vc() {/,/^print(best)/p' "$TUC_REPO/.forgejo/module-ci.sh"
    sed -n '/^VC=\$((BUILT_VC + VERSION_CODE_OFFSET))$/,/^\[ "\$VC" -ge "\$VERSION_CODE_FLOOR" \]/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'echo "VC=$VC"'
  } > "$VW/vc.sh"
  # fake curl: -H takes a literal header, @- or @<file>; without the token header it fails like the forge
  cat > "$VW/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$VCW_CALLS"
m=GET; u=; prev=; hdrs=
for a in "$@"; do
  case "$prev" in
    -X) m=$a ;;
    -H) case "$a" in
          @-) hdrs="$hdrs$(cat)
" ;;
          @*) hdrs="$hdrs$(cat "${a#@}")
" ;;
          *) hdrs="$hdrs$a
" ;;
        esac ;;
  esac
  prev=$a; u=$a
done
case "$hdrs" in *"Authorization: token $VCW_TOKEN"*) ;; *) echo "stub: no token header" >&2; exit 22 ;; esac
case "$m $u" in
  "GET "*"/releases?limit=50") [ "$VCW_LIST" = fail ] && exit 22; cat "$VCW_LIST" ;;
  *) echo "stub: unexpected $m $u" >&2; exit 22 ;;
esac
EOF
  chmod 755 "$VW/bin/curl"
  vc_tok="$(printf 'fixture-%s-%s' tok 42)"
  # vc_repo <dir> <update.json at the first commit|-> [<update.json at main's tip>]
  vc_repo() {
    mkdir -p "$1/.forgejo" && git init -q "$1" || return 1
    for _j in "$2" ${3+"$3"}; do
      if [ "$_j" = - ]; then printf 'x\n' > "$1/other"; else printf '%s\n' "$_j" > "$1/.forgejo/update.json"; fi
      (cd "$1" && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm c) || return 1
    done
  }
  vc_list() { printf '%s\n' "$2" > "$VW/$1.json"; }
  vc_run() {
    : > "$VW/calls"
    (cd "$VW/$1" && RELEASE_TOKEN=$vc_tok VCW_TOKEN=$vc_tok VCW_LIST=$2 VCW_CALLS=$VW/calls PATH="$VW/bin:$PATH" TMPDIR=$VW \
      && export RELEASE_TOKEN VCW_TOKEN VCW_LIST VCW_CALLS PATH TMPDIR && bash "$VW/vc.sh") > "$VW/out" 2> "$VW/err"
  }
  # vc_case <name> <repo> <list> <want VC=n | none>
  vc_case() {
    vc_run "$2" "$3"; _rc=$?
    if grep -q -F -- "$vc_tok" "$VW/calls" "$VW/err" "$VW/out"; then
      ko "release versionCode: $1: the token reached curl's argv or the log"
    elif [ "$4" = none ] && [ "$_rc" -ne 0 ] && ! grep -q '^VC=' "$VW/out"; then
      ok "release versionCode: $1: stops before anything is published"
    elif [ "$4" != none ] && [ "$_rc" -eq 0 ] && [ "$(cat "$VW/out")" = "$4" ]; then
      ok "release versionCode: $1: $4"
    else
      ko "release versionCode: $1 (rc=$_rc, want $4): $(tr '\n' ' ' < "$VW/out") $(tail -n 2 "$VW/err" | tr '\n' ' ')"
    fi
  }
  if ! grep -q '^VC=\$((BUILT_VC' "$VW/vc.sh" || ! grep -q 'VERSION_CODE_FLOOR" \]' "$VW/vc.sh" \
    || ! grep -q '^api() {' "$VW/vc.sh" || ! grep -q '^AUTH_H=' "$VW/vc.sh"; then
    ko "release versionCode: VC=/floor statements, api() or the auth header not found in module-ci.sh"
  elif ! vc_repo "$VW/same" '{"version": "v1-ci1", "versionCode": 7}' \
    || ! vc_repo "$VW/tip" '{"version": "v1-ci1", "versionCode": 2}' '{"version": "v1-ci2", "versionCode": 9}' \
    || ! vc_repo "$VW/none" - \
    || ! vc_repo "$VW/str" '{"version": "v1-ci1", "versionCode": "7"}' \
    || ! vc_repo "$VW/bad" 'not json'; then
    ko "release versionCode: fixture repos could not be created"
  else
    vc_list low '[{"id": 3, "draft": false, "body": "Built.\nversionCode 3\nsha256 x"}]'
    vc_list high '[{"id": 4, "draft": false, "body": "Built.\nversionCode 12\nsha256 x"}, {"id": 2, "draft": false, "body": "Built.\nversionCode 5"}]'
    vc_list order '[{"id": 95, "draft": true, "body": "versionCode 20"}, {"id": 90, "draft": false, "body": "Built.\r\nversionCode 9\r\n"}, {"id": 50, "draft": false, "body": "Built.\nversionCode 14\nsha256 x"}, {"id": 40, "draft": false, "body": "no number"}]'
    vc_list empty '[]'
    vc_case "update.json on main holds the built+offset code" same "$VW/low.json" VC=8
    vc_case "update.json at main's tip, not the dispatched commit" tip "$VW/low.json" VC=10
    vc_case "a published release above update.json" same "$VW/high.json" VC=13
    vc_case "highest versionCode, not the highest id; drafts not counted" same "$VW/order.json" VC=15
    vc_case "no update.json, no releases" none "$VW/empty.json" VC=7
    vc_case "versionCode in update.json is not a number" str "$VW/low.json" none
    vc_case "update.json is not JSON" bad "$VW/low.json" none
    # the body's lines this script writes are above its first empty line: a versionCode line in the
    # changelog text below it (LF or CRLF), or in a hand-made release's text, is not a release's
    vc_list notes '[{"id": 4, "draft": false, "body": "Built.\nversionCode 12\nsha256 x\n\n### Fork fixes after v1-ci1\nversionCode 900"}, {"id": 5, "draft": false, "body": "hand-made release\r\n\r\nversionCode 950"}]'
    vc_case "a versionCode line in a body's changelog text (after its first blank line) not counted" same "$VW/notes.json" VC=13
    vc_case "release list unreadable" same fail none
    # module-ci.sh notes() and the body lines after it, cut from the script and run in a release clone
    # whose update.json names the last release 1.0-ci4: the changelog section headed "... after 1.0-ci4"
    # as written (backticks, $, quotes, a versionCode line) after a blank line, not the older section or
    # what follows "---"; with no such section the body stays as it was
    NTD="$VW/notes"
    rm -rf "$NTD"; mkdir -p "$NTD"; git init -q "$NTD"
    printf '%s\n' '{"version": "1.0-ci4", "versionCode": 5}' > "$NTD/u.json"
    printf '%s\n' '# Changelog' '' '### Fork fixes after 1.0-ci3' '' '* an older fix' '' '### Fork fixes after 1.0-ci4' '' \
        '* a `ctl.sh` fix for $HOME "quoted"' 'versionCode 9999' '' '---' '' '## 0.9' '' '* upstream text' > "$NTD/CL.md"
    (cd "$NTD" && git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm c)
    nt_prog='/^notes() {/,/^\[ -z "$NOTES" \] || BODY=/p'
    nt_run() { (cd "$NTD" && CHANGELOG_PATH=CL.md UPDATE_JSON_PATH=u.json SRC_SHA="$(git rev-parse HEAD)" BODY="$(printf 'Built by module-release #1.\nversionCode 6')" \
        bash -c 'set -euo pipefail; eval "$(sed -n "$2" "$1")"; printf "%s" "$BODY"' _ "$TUC_REPO/.forgejo/module-ci.sh" "$nt_prog" 2>&1); }
    nt_got=$(nt_run)
    nt_want=$(printf '%s\n' 'Built by module-release #1.' 'versionCode 6' '' '### Fork fixes after 1.0-ci4' '' '* a `ctl.sh` fix for $HOME "quoted"' 'versionCode 9999')
    printf '%s\n' '{"version": "1.0-ci5", "versionCode": 6}' > "$NTD/u.json"
    (cd "$NTD" && git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm c)
    nt_none=$(nt_run)
    nt_none_want=$(printf 'Built by module-release #1.\nversionCode 6')
    if [ "$nt_got" = "$nt_want" ]; then ok "release body: the changelog section after the last release, as written, after a blank line; not the older one or what follows ---"; else ko "release body: the changelog section after the last release, as written, after a blank line; not the older one or what follows ---"; fi
    if [ "$nt_none" = "$nt_none_want" ]; then ok "release body: no changelog section after the last release: the body as it was"; else ko "release body: no changelog section after the last release: the body as it was"; fi
    # a section longer than 60000 characters JSON-escaped is cut at a whole character, at most 60000
    # escaped (a non-ASCII character is 6 of them): the request stays below Linux's argument limit
    python3 -I -c 'import sys; sys.stdout.buffer.write(("# Changelog\n\n### Fork fixes after 1.0-ci5\n\n" + "\u00e9" * 20000 + "\n").encode())' > "$NTD/CL.md"
    (cd "$NTD" && git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm c)
    nt_long=$(nt_run | python3 -I -c 'import json,sys
b = sys.stdin.buffer.read().decode(); head = "Built by module-release #1.\nversionCode 6\n\n"
want = "### Fork fixes after 1.0-ci5\n\n" + "\u00e9" * 20000
s = b[len(head):] if b.startswith(head) else ""; n = len(json.dumps(s)) - 2
print("cut" if s and want.startswith(s) and 60000 - 6 < n <= 60000 else "escaped length %d" % n)')
    if [ "$nt_long" = cut ]; then ok "release body: a changelog section over 60000 escaped characters is cut at a whole character to at most 60000"; else ko "release body: a changelog section over 60000 escaped characters is cut at a whole character to at most 60000: $nt_long"; fi
  fi
else
  skip "release versionCode (host-only: needs bash, python3 and git)"
fi

# -- release zip (module-ci.sh release): version, versionCode and updateJson written into the built
# zip's module.prop (a duplicate key dropped, a missing one added), the tag and zip name, the module.prop
# hash replaced in a verify entry and a .sha256 sidecar, a stale sidecar refused. Real: log/die/prop_get/
# sha and the statements from the built.prop read to VERSION=, and from TAG= to the zip sha256 log line,
# cut from .forgejo/module-ci.sh; run on fixture zips. Nothing is fetched or published.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v unzip >/dev/null 2>&1; then
  ZW="$TUC_WORK"/release-zip; mkdir -p "$ZW"
  {
    echo 'set -euo pipefail'
    echo 'SERVER_URL=https://forge.invalid REPOSITORY=example/mod ZIP_PREFIX=Mod UPDATE_JSON_PATH=.forgejo/update.json'
    echo 'CHANGELOG_PATH= SRC_SHA=0123456789abcdef0123456789abcdef01234567 RUN_NUMBER=7 REL=$1 VC=21'
    sed -n '/^log() {/p; /^die() {/p; /^prop_get() {/p; /^sha() {/p' "$TUC_REPO/.forgejo/module-ci.sh"
    sed -n '/^unzip -p "\$REL\/module.zip" module.prop > "\$REL\/built.prop"/,/^VERSION="/p' "$TUC_REPO/.forgejo/module-ci.sh"
    sed -n '/^TAG="\$(printf/,/^log "zip \$ZIP_NAME sha256/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'printf "%s\n" "$TAG" "$ZIP_NAME" "$ZIP_SHA" > "$REL/result"'
  } > "$ZW/zip.sh"
  # fixture zip: module.prop, service.sh and extra <name>=<text> entries (@H@: sha256 of that module.prop,
  # @S@: sha256 of service.sh)
  cat > "$ZW/mk.py" <<'EOF'
import hashlib, sys, zipfile
dst, prop, extra = sys.argv[1], sys.argv[2].encode(), sys.argv[3:]
h = hashlib.sha256(prop).hexdigest()
s = hashlib.sha256(b"echo service\n").hexdigest()
with zipfile.ZipFile(dst, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("module.prop", prop)
    z.writestr("service.sh", b"echo service\n")
    for e in extra:
        n, t = e.split("=", 1)
        z.writestr(n, t.replace("@H@", h).replace("@S@", s).encode())
EOF
  # zw_case <dir> <module.prop text> [<name>=<text> ...]: builds $ZW/<dir>/module.zip, runs the cut statements
  zw_case() {
    _d="$ZW/$1"; shift; mkdir -p "$_d"
    python3 -I "$ZW/mk.py" "$_d/module.zip" "$@" && bash "$ZW/zip.sh" "$_d" > "$_d/out" 2>&1
  }
  zw_prop() { unzip -p "$ZW/$1/$2" module.prop; }
  if ! grep -q '^VERSION="' "$ZW/zip.sh" || ! grep -q '^TAG="' "$ZW/zip.sh" || ! grep -q '^ZIP_SHA=' "$ZW/zip.sh" \
    || ! grep -q '^prop_get() {' "$ZW/zip.sh"; then
    ko "release zip: VERSION=/TAG=/ZIP_SHA= statements or prop_get() not found in module-ci.sh"
  else
    U=https://forge.invalid/example/mod/raw/branch/main/.forgejo/update.json
    if zw_case ci "$(printf 'id=mod\nversion=v5.4-ci18\nversionCode=10\nversionCode=99\nupdateJson=https://example.invalid/u.json\nauthor=a')" \
      && [ "$(zw_prop ci Mod-v5.4-ci7.zip)" = "$(printf 'id=mod\nversion=v5.4-ci7\nversionCode=21\nupdateJson=%s\nauthor=a' "$U")" ] \
      && [ "$(sed -n 1,2p "$ZW/ci/result" | tr '\n' ' ')" = "v5.4-ci7 Mod-v5.4-ci7.zip " ] \
      && [ "$(sed -n 3p "$ZW/ci/result")" = "$(sha256sum "$ZW/ci/Mod-v5.4-ci7.zip" | cut -d' ' -f1)" ] \
      && [ "$(unzip -p "$ZW/ci/Mod-v5.4-ci7.zip" service.sh)" = "echo service" ]; then
      ok "release zip: version, versionCode and updateJson rewritten, duplicate key dropped, tag and sha256"
    else ko "release zip: rewrite: $(tail -n 2 "$ZW/ci/out" | tr '\n' ' ') $(zw_prop ci Mod-v5.4-ci7.zip 2>/dev/null | tr '\n' ' ')"; fi
    if zw_case fork "$(printf 'id=mod\nversion=v1.0-fork2\nversionCode=3')" \
      && [ "$(zw_prop fork Mod-v1.0-ci7.zip)" = "$(printf 'id=mod\nversion=v1.0-ci7\nversionCode=21\nupdateJson=%s' "$U")" ]; then
      ok "release zip: -forkN suffix replaced, missing updateJson added"
    else ko "release zip: fork suffix: $(tail -n 2 "$ZW/fork/out" | tr '\n' ' ')"; fi
    if zw_case odd "$(printf 'version=My Mod 2\nversionCode=1\nupdateJson=x')" \
      && [ "$(sed -n 1,2p "$ZW/odd/result" | tr '\n' ' ')" = "vMy-Mod-2-ci7 Mod-vMy-Mod-2-ci7.zip " ]; then
      ok "release zip: a version with spaces gives a clean v-prefixed tag"
    else ko "release zip: tag of 'My Mod 2': $(cat "$ZW/odd/result" "$ZW/odd/out" 2>/dev/null | tr '\n' ' ')"; fi
    if zw_case side "$(printf 'version=v2\nversionCode=1\nupdateJson=x')" 'module.prop.sha256=@H@' 'verify.sh=want @H@ module.prop' \
      'service.sh.sha256=@S@' \
      && _n=$(zw_prop side Mod-v2-ci7.zip | sha256sum | cut -d' ' -f1) \
      && [ "$(unzip -p "$ZW/side/Mod-v2-ci7.zip" module.prop.sha256)" = "$_n" ] \
      && [ "$(unzip -p "$ZW/side/Mod-v2-ci7.zip" verify.sh)" = "want $_n module.prop" ]; then
      ok "release zip: module.prop hash replaced in a sidecar and a verify entry"
    else ko "release zip: hash entries: $(tail -n 2 "$ZW/side/out" | tr '\n' ' ')"; fi
    if ! zw_case stale "$(printf 'version=v2\nversionCode=1\nupdateJson=x')" 'service.sh.sha256=0000' \
      && grep -q 'sidecar service.sh.sha256 does not match service.sh' "$ZW/stale/out" && [ ! -e "$ZW/stale/result" ]; then
      ok "release zip: a stale .sha256 sidecar stops the release"
    else ko "release zip: stale sidecar not refused: $(tail -n 2 "$ZW/stale/out" | tr '\n' ' ')"; fi
    # prop_get under pipefail: a reader that stops after the first line (head) leaves the writer to die of
    # SIGPIPE (exit 141) once the matches fill more than one write; every duplicate is read, the first wins
    _dup=$(printf 'id=mod\nversion=v5.4-ci18\nversionCode=10'; i=0; while [ "$i" -lt 6000 ]; do printf '\nversion=v0-ci1'; i=$((i + 1)); done)
    if zw_case dup "$_dup" \
      && [ "$(zw_prop dup Mod-v5.4-ci7.zip)" = "$(printf 'id=mod\nversion=v5.4-ci7\nversionCode=21\nupdateJson=%s' "$U")" ]; then
      ok "release zip: thousands of duplicate version= lines: the first is read, no SIGPIPE"
    else ko "release zip: duplicate lines: $(tail -n 2 "$ZW/dup/out" | tr '\n' ' ')"; fi
  fi
else
  skip "release zip (host-only: needs bash, python3 and unzip)"
fi

# -- release body (module-ci.sh release): the lines other tools parse (versionCode, sha256) stay as
# they are; a changelog link and the commits since the previous release tag (the newest v* tag that is
# an ancestor of the released commit, the CI's own update.json commits left out) follow. Real:
# release_vc and the statements between the tag check and the draft request, cut from
# .forgejo/module-ci.sh; run in a fixture repo.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v git >/dev/null 2>&1; then
  BDW="$TUC_WORK"/release-body; mkdir -p "$BDW/repo"
  {
    echo 'set -euo pipefail'
    echo 'RUN_NUMBER=9 DESC= VC=21 ZIP_SHA=abc123 ZIP_NAME=Mod-v1-ci9.zip UPDATE_URL=https://forge.invalid/u.json'
    echo 'SIG_NAME=Mod-v1-ci9.zip.sig SIGN_PUB=release-signing.pub'
    echo 'SRC_SHA=$1 CHANGELOG_URL=$2'
    sed -n '/^release_vc() {/,/^print(best)/p' "$TUC_REPO/.forgejo/module-ci.sh"
    awk '/^\[ "\$\(http_code "\/tags\/\$TAG"\)" = 404 \]/ { on = 1; next } /^REQ="\$\(python3 -I -c .import json,sys;print\(json.dumps\(\{"tag_name"/ { exit } on' \
      "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'printf "%s\n" "$BODY" > body'
    echo 'python3 -I -c "import json,sys; print(json.dumps([{\"draft\": False, \"body\": sys.argv[1]}]))" "$BODY" | release_vc > vc'
  } > "$BDW/body.sh"
  bd_commit() { (cd "$BDW/repo" && printf '%s\n' "$1" >> f && git add f && git -c user.name=t -c user.email=t@example.invalid commit -qm "$1"); }
  bd_run() { (cd "$BDW/repo" && bash "$BDW/body.sh" "$(git rev-parse HEAD)" "$1") > "$BDW/out" 2>&1; }
  _bd_head='Built by module-release #9 from '
  if ! grep -q '^BODY=' "$BDW/body.sh" || ! grep -q '^release_vc() {' "$BDW/body.sh"; then
    ko "release body: BODY= statement or release_vc() not found in module-ci.sh"
  elif ! (cd "$BDW/repo" && git init -q) || ! bd_commit "first"; then
    ko "release body: fixture repo could not be created"
  else
    if bd_run "" && [ "$(sed -n 2,4p "$BDW/repo/body" | tr '\n' '|')" = "versionCode 21|sha256 abc123  Mod-v1-ci9.zip|updateJson https://forge.invalid/u.json|" ] \
      && [ "$(wc -l < "$BDW/repo/body")" -eq 6 ] && [ "$(cat "$BDW/repo/vc")" = 21 ]; then
      ok "release body: no previous tag, no changelog: the four lines as before, then the signature line"
    else ko "release body: no tag: $(tr '\n' '|' < "$BDW/repo/body" 2>/dev/null) $(tail -n 2 "$BDW/out" | tr '\n' ' ')"; fi
    # how to check the zip's signature: below the parsed lines, after a blank line
    _bd_sig='Signature: verify Mod-v1-ci9.zip.sig with release-signing.pub from the repository (OpenSSL 3.0 or newer): `openssl pkeyutl -verify -rawin -pubin -inkey release-signing.pub -in Mod-v1-ci9.zip -sigfile Mod-v1-ci9.zip.sig`'
    if bd_run "" && [ "$(sed -n '5,$p' "$BDW/repo/body" | tr '\n' '|')" = "|$_bd_sig|" ] && [ "$(cat "$BDW/repo/vc")" = 21 ]; then
      ok "release body: the command that verifies the signature, after a blank line below the parsed lines"
    else ko "release body: signature line: $(tr '\n' '|' < "$BDW/repo/body" 2>/dev/null) $(tail -n 2 "$BDW/out" | tr '\n' ' ')"; fi
    git -C "$BDW/repo" tag v1-ci8
    bd_commit "update.json: v1-ci8 (versionCode 20)" && bd_commit "fix the thing" && bd_commit "versionCode 99 in a subject" \
      && bd_commit "update.json: v1-ci8b (versionCode 20)"
    if bd_run "https://forge.invalid/raw/CHANGELOG.md" \
      && [ "$(sed -n 1p "$BDW/repo/body" | cut -c1-${#_bd_head})" = "$_bd_head" ] \
      && [ "$(sed -n 2,4p "$BDW/repo/body" | tr '\n' '|')" = "versionCode 21|sha256 abc123  Mod-v1-ci9.zip|updateJson https://forge.invalid/u.json|" ] \
      && [ "$(sed -n '5,$p' "$BDW/repo/body" | tr '\n' '|')" = "Changelog: https://forge.invalid/raw/CHANGELOG.md||$_bd_sig||Changes since v1-ci8:|- versionCode 99 in a subject|- fix the thing|" ] \
      && [ "$(cat "$BDW/repo/vc")" = 21 ]; then
      ok "release body: changelog link and the commits since the previous tag, update.json commits left out, versionCode line unchanged"
    else ko "release body: changes: $(tr '\n' '|' < "$BDW/repo/body" 2>/dev/null) vc=$(cat "$BDW/repo/vc" 2>/dev/null) $(tail -n 2 "$BDW/out" | tr '\n' ' ')"; fi
  fi
else
  skip "release body (host-only: needs bash, python3 and git)"
fi


# -- release publish checks (module-ci.sh release): a release stops when a release or tag of its name
# already exists (or the check cannot tell), when the published tag points at another commit, when the
# zip or its .sig downloaded anonymously is not the one built and signed, or when the update.json feed
# still answers an older versionCode. Real: log/die/sha/jget/api/http_code and each check block, cut
# alone from .forgejo/module-ci.sh by its own first and last lines; stubbed: curl (fake forge at
# https://forge.invalid) and sleep; a throwaway Ed25519 key signs the fixture zip.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v openssl >/dev/null 2>&1 && openssl genpkey -algorithm ed25519 -out "$TUC_WORK/publish-probe.pem" >/dev/null 2>&1; then
  PW="$TUC_WORK"/release-publish; rm -rf "$PW"; mkdir -p "$PW/bin" "$PW/rel"
  _pw_m="$TUC_REPO/.forgejo/module-ci.sh"
  # pw_cut <name> <sed program>: the shared statements, the check block, then a closing line
  pw_cut() {
    {
      echo 'set -euo pipefail'
      echo 'API=https://forge.invalid/api/v1/repos/example/mod TAG=v1-ci9 SRC_SHA=0123456789abcdef0123456789abcdef01234567 VC=21'
      echo 'REL=$1 ZIP_SHA=$2 ZIP_URL=https://forge.invalid/example/mod/releases/download/v1-ci9/Mod-v1-ci9.zip'
      echo 'UPDATE_URL=https://forge.invalid/example/mod/raw/branch/main/.forgejo/update.json'
      echo 'AUTH_DIR=$(mktemp -d) AUTH_H=$AUTH_DIR/header; : > "$AUTH_H"'
      sed -n '/^log() {/p; /^die() {/p; /^sha() {/p; /^jget() {/,/^print(d)/p; /^api() {/,/^}/p; /^http_code() {/p' "$_pw_m"
      sed -n "$2" "$_pw_m"
      echo 'echo "check passed"'
    } > "$PW/$1.sh"
  }
  pw_cut exists '/^\[ "\$(http_code "\/releases\/tags\/\$TAG")" = 404 \]/,/^\[ "\$(http_code "\/tags\/\$TAG")" = 404 \]/p'
  pw_cut tag '/^TAG_SHA="\$(api GET "\/tags\/\$TAG" | jget commit.sha)"$/,/^\[ "\$TAG_SHA" = "\$SRC_SHA" \]/p'
  pw_cut zip '/^for i in 1 2 3 4 5; do curl -fsSL .* -o "\$REL\/anon.zip" "\$ZIP_URL"/,/^\[ "\$(sha "\$REL\/anon.zip")" = "\$ZIP_SHA" \]/p'
  pw_cut sig '/^for i in 1 2 3 4 5; do curl -fsSL .* -o "\$REL\/anon.sig" "\$ZIP_URL.sig"/,/^log "published \$TAG"$/p'
  pw_cut feed '/^got=""$/,/^\[ "\$got" = "\$VC" \]/p'
  # fake curl: a -w request (http_code) prints $PW_REL_CODE or $PW_TAG_CODE; the tag answers $PW_TAG_SHA;
  # a download (-o) of the zip or the .sig writes $PW_ANON_ZIP or $PW_ANON_SIG; the feed answers
  # $PW_FEED_VC; every call is logged as "METHOD URL"
  cat > "$PW/bin/curl" <<'EOF'
#!/bin/sh
m=GET; p=; o=; w=; for a in "$@"; do [ "$p" = -X ] && m=$a; [ "$p" = -o ] && o=$a; [ "$p" = -w ] && w=1; p=$a; u=$a; done
echo "$m $u" >> "$PW_CALLS"
if [ -n "$w" ]; then
  case "$u" in */releases/tags/*) printf '%s' "$PW_REL_CODE" ;; */tags/*) printf '%s' "$PW_TAG_CODE" ;; esac
  exit 0
fi
case "$u" in
  */api/v1/repos/example/mod/tags/v1-ci9) printf '{"commit": {"sha": "%s"}}' "$PW_TAG_SHA" ;;
  *.zip.sig) cat "$PW_ANON_SIG" > "$o" ;;
  *.zip) cat "$PW_ANON_ZIP" > "$o" ;;
  */update.json) printf '{"versionCode": %s}' "$PW_FEED_VC" ;;
  *) echo "stub: unexpected $m $u" >&2; exit 22 ;;
esac
EOF
  printf '#!/bin/sh\nexit 0\n' > "$PW/bin/sleep"
  chmod 755 "$PW/bin/curl" "$PW/bin/sleep"
  head -c 4096 /dev/urandom > "$PW/good.zip"; head -c 4096 /dev/urandom > "$PW/other.zip"
  _pw_sha=$(sha256sum "$PW/good.zip" | cut -d' ' -f1)
  openssl genpkey -algorithm ed25519 -out "$PW/key.pem" >/dev/null 2>&1 \
    && openssl pkey -in "$PW/key.pem" -pubout -out "$PW/rel/sign.pub" \
    && openssl pkeyutl -sign -rawin -inkey "$PW/key.pem" -in "$PW/good.zip" -out "$PW/good.sig" \
    && openssl pkeyutl -sign -rawin -inkey "$PW/key.pem" -in "$PW/other.zip" -out "$PW/other.sig"
  _pw_keys=$?
  # pw_case <label> <cut> <pass | the die message> [NAME=value ...]: the cut runs with a good release's
  # answers, the given ones replacing them
  pw_case() {
    _pl=$1 _ps=$2 _pw=$3; shift 3
    : > "$PW/calls"; cat "$PW/good.zip" > "$PW/rel/anon.zip"
    env PATH="$PW/bin:$PATH" TMPDIR="$PW" PW_CALLS="$PW/calls" PW_REL_CODE=404 PW_TAG_CODE=404 \
      PW_TAG_SHA=0123456789abcdef0123456789abcdef01234567 PW_ANON_ZIP="$PW/good.zip" PW_ANON_SIG="$PW/good.sig" PW_FEED_VC=21 \
      "$@" bash "$PW/$_ps.sh" "$PW/rel" "$_pw_sha" > "$PW/err" 2>&1
    _prc=$?
    if [ "$_pw" = pass ]; then
      if [ "$_prc" = 0 ] && grep -q '^check passed$' "$PW/err"; then ok "release publish checks: $_pl"
      else ko "release publish checks: $_pl (rc=$_prc): $(tr '\n' ';' < "$PW/calls") $(tail -n 2 "$PW/err" | tr '\n' ' ')"; fi
    elif [ "$_prc" != 0 ] && grep -q -F -x -- "ERROR: $_pw" "$PW/err" && ! grep -q '^check passed$' "$PW/err"; then
      ok "release publish checks: $_pl"
    else ko "release publish checks: $_pl (rc=$_prc, want ERROR: $_pw): $(tail -n 2 "$PW/err" | tr '\n' ' ')"; fi
  }
  # each cut must hold its first and last line and nothing of the steps after the publish
  _pw_bad=""
  for _pc in "exists|\"/releases/tags/\$TAG\")\" = 404 ]|\"/tags/\$TAG\")\" = 404 ]" \
    "tag|TAG_SHA=\"\$(api GET|[ \"\$TAG_SHA\" = \"\$SRC_SHA\" ]" \
    "zip|-o \"\$REL/anon.zip\"|[ \"\$(sha \"\$REL/anon.zip\")\" = \"\$ZIP_SHA\" ]" \
    "sig|-o \"\$REL/anon.sig\"|log \"published \$TAG\"" \
    "feed|got=\"\"|[ \"\$got\" = \"\$VC\" ]"; do
    _pn=${_pc%%"|"*}; _pr=${_pc#*"|"}; _pa=${_pr%%"|"*}; _pb=${_pr#*"|"}
    if ! grep -q -F -- "$_pa" "$PW/$_pn.sh" || ! grep -q -F -- "$_pb" "$PW/$_pn.sh" \
      || grep -q -e 'git_auth' -e 'push_mirrors-sync' -e '^log "done' "$PW/$_pn.sh"; then _pw_bad="$_pw_bad $_pn"; fi
  done
  if [ -n "$_pw_bad" ] || ! grep -q '^http_code() {' "$PW/exists.sh" || ! grep -q '^sha() {' "$PW/zip.sh"; then
    ko "release publish checks: check blocks not found in module-ci.sh:$_pw_bad"
  elif [ "$_pw_keys" != 0 ]; then
    ko "release publish checks: throwaway signing key or signatures could not be made"
  else
    _pw_url=https://forge.invalid/example/mod/releases/download/v1-ci9/Mod-v1-ci9.zip
    _pw_feed=https://forge.invalid/example/mod/raw/branch/main/.forgejo/update.json
    pw_case "no release and no tag of the name: the release goes on" exists pass
    pw_case "a release of the name exists: stops the release" exists "release v1-ci9 exists (or the check failed)" PW_REL_CODE=200
    pw_case "the release check gets no answer it knows: stops the release" exists "release v1-ci9 exists (or the check failed)" PW_REL_CODE=500
    pw_case "a tag of the name exists: stops the release" exists "tag v1-ci9 exists (or the check failed)" PW_TAG_CODE=200
    pw_case "the published tag is at the built commit: the release goes on" tag pass
    pw_case "the published tag points at another commit: stops the release" tag \
      "published tag v1-ci9 points at fedcba9876543210fedcba9876543210fedcba98, expected 0123456789abcdef0123456789abcdef01234567" \
      PW_TAG_SHA=fedcba9876543210fedcba9876543210fedcba98
    pw_case "the anonymous zip download is the built zip: the release goes on" zip pass
    pw_case "the anonymous zip download differs: stops the release" zip "anonymous download of $_pw_url differs" PW_ANON_ZIP="$PW/other.zip"
    pw_case "the anonymous .sig download verifies: the release goes on" sig pass
    pw_case "the anonymous .sig download does not verify: stops the release" sig "anonymous download of $_pw_url.sig does not verify" PW_ANON_SIG="$PW/other.sig"
    pw_case "the feed answers the new versionCode: the release goes on" feed pass
    pw_case "the feed still answers an older versionCode: stops the release" feed "$_pw_feed answers versionCode '20', expected 21" PW_FEED_VC=20
  fi
else
  skip "release publish checks (host-only: needs bash, python3 and an openssl with Ed25519)"
fi

# -- release update.json (module-ci.sh release): after publish the update.json commit reaches main also
# when main moved between its fetch and its push (a push by someone else: made again on the new tip, that
# commit kept), a push whose reply was lost (applied, reported failed) adds no second commit, and a
# failed fetch of main is tried again. Real:
# log/die and the statements from the update.json comment to the feed check, cut from
# .forgejo/module-ci.sh; git_auth is plain git against a local bare repo, sleep a stub.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v git >/dev/null 2>&1; then
  UJW="$TUC_WORK"/release-uj; mkdir -p "$UJW/bin"
  printf '#!/bin/sh\nexit 0\n' > "$UJW/bin/sleep"; chmod 755 "$UJW/bin/sleep"
  {
    echo 'set -euo pipefail'
    echo 'UPDATE_JSON_PATH=.forgejo/update.json VERSION=v1-ci9 VC=21 ZIP_URL=https://forge.invalid/z.zip CHANGELOG_URL= SYNC_ROOT_PROP= ZIP=/dev/null'
    sed -n '/^log() {/p; /^die() {/p' "$TUC_REPO/.forgejo/module-ci.sh"
    # git_auth: on the first push, another clone pushes to main first (race), or the push is made
    # and reported failed (lost); the first fetch fails (fetchfail)
    echo 'git_auth() {'
    echo '  if [ "$1" = fetch ] && [ "$UJ_MODE" = fetchfail ] && [ ! -e "$UJW/fetched" ]; then : > "$UJW/fetched"; return 1; fi'
    echo '  if [ "$1" = push ] && [ ! -e "$UJW/pushed" ]; then : > "$UJW/pushed"'
    echo '    case "$UJ_MODE" in'
    echo '      race) (cd "$UJW/other" && git pull -q origin main && echo w >> w && git add w && git commit -qm worker && git push -q origin HEAD:refs/heads/main) || return 1 ;;'
    echo '      lost) git "$@"; return 1 ;;'
    echo '    esac'
    echo '  fi'
    echo '  git "$@"'
    echo '}'
    awk '/^# update.json \(and the fork-owned module.prop\) in main$/ { on = 1 } /^got=""$/ { exit } on' "$TUC_REPO/.forgejo/module-ci.sh"
  } > "$UJW/uj.sh"
  uj_case() {
    rm -rf "$UJW/origin.git" "$UJW/seed" "$UJW/rel" "$UJW/other" "$UJW/pushed" "$UJW/fetched"
    git init -q --bare "$UJW/origin.git" && git init -q "$UJW/seed" || return 1
    (cd "$UJW/seed" && mkdir .forgejo && echo '{"versionCode": 20}' > .forgejo/update.json && git add -A \
      && git commit -qm seed && git push -q "$UJW/origin.git" HEAD:refs/heads/main) || return 1
    git clone -q -b main "$UJW/origin.git" "$UJW/rel" && git clone -q -b main "$UJW/origin.git" "$UJW/other" || return 1
    (cd "$UJW/rel" && env PATH="$UJW/bin:$PATH" UJW="$UJW" UJ_MODE="$1" bash "$UJW/uj.sh") > "$UJW/out" 2>&1
  }
  uj_log() { git -C "$UJW/origin.git" log --format=%s main | tr '\n' '|'; }
  uj_vc() { git -C "$UJW/origin.git" show main:.forgejo/update.json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["versionCode"])'; }
  export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
  if ! grep -q 'git_auth push -q origin HEAD:refs/heads/main' "$UJW/uj.sh" || ! grep -q 'git commit -q -m "update.json: ' "$UJW/uj.sh"; then
    ko "release update.json: the update.json statements not found in module-ci.sh"
  else
    uj_case race; _rc=$?
    if [ "$_rc" = 0 ] && [ "$(uj_log)" = "update.json: v1-ci9 (versionCode 21)|worker|seed|" ] && [ "$(uj_vc)" = 21 ]; then
      ok "release update.json: main moved before the push: the commit is made again on the new tip, the other commit kept"
    else ko "release update.json: main moved (rc=$_rc): $(uj_log) $(tail -n 2 "$UJW/out" | tr '\n' ' ')"; fi
    uj_case lost; _rc=$?
    if [ "$_rc" = 0 ] && [ "$(uj_log)" = "update.json: v1-ci9 (versionCode 21)|seed|" ] && [ "$(uj_vc)" = 21 ]; then
      ok "release update.json: a push applied but reported failed: no second commit, no failure"
    else ko "release update.json: lost push reply (rc=$_rc): $(uj_log) $(tail -n 2 "$UJW/out" | tr '\n' ' ')"; fi
    uj_case fetchfail; _rc=$?
    if [ "$_rc" = 0 ] && [ "$(uj_log)" = "update.json: v1-ci9 (versionCode 21)|seed|" ] && [ "$(uj_vc)" = 21 ]; then
      ok "release update.json: a failed fetch of main is tried again, the commit made once"
    else ko "release update.json: failed fetch (rc=$_rc): $(uj_log) $(tail -n 2 "$UJW/out" | tr '\n' ' ')"; fi
  fi
  unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
else
  skip "release update.json (host-only: needs bash, python3 and git)"
fi

# -- release mirror sync (module-ci.sh release): after the feed check the release asks the forge once to
# sync the repository's push mirrors (the tag push and the update.json push can reach a mirror out of
# order, which then rejects one); the release is already live, so a failed request only logs a warning.
# Real: log/die/api and the statements after the feed check up to the "done" log line, cut from
# .forgejo/module-ci.sh; stubbed: curl (fake forge at https://forge.invalid).
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1; then
  MW="$TUC_WORK"/release-mirror; mkdir -p "$MW/bin"
  {
    echo 'set -euo pipefail'
    echo 'API=https://forge.invalid/api/v1/repos/example/mod'
    echo 'AUTH_DIR=$(mktemp -d) AUTH_H=$AUTH_DIR/header; : > "$AUTH_H"'
    sed -n '/^log() {/p; /^die() {/p; /^api() {/,/^}/p' "$TUC_REPO/.forgejo/module-ci.sh"
    awk '/^\[ "\$got" = "\$VC" \] \|\| die / { on = 1; next } /^log "done: / { exit } on' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'echo "release finished"'
  } > "$MW/m.sh"
  # fake curl: logs "METHOD URL", exits $MIRROR_RC
  cat > "$MW/bin/curl" <<EOF
#!/bin/sh
m=GET; p=; for a in "\$@"; do [ "\$p" = -X ] && m=\$a; p=\$a; u=\$a; done
echo "\$m \$u" >> "$MW/calls"
exit "\${MIRROR_RC:-0}"
EOF
  chmod 755 "$MW/bin/curl"
  mw_run() { : > "$MW/calls"; env PATH="$MW/bin:$PATH" TMPDIR="$MW" MIRROR_RC="$1" bash "$MW/m.sh" > "$MW/err" 2>&1; }
  _mw_post='POST https://forge.invalid/api/v1/repos/example/mod/push_mirrors-sync'
  if ! grep -q '^\[ "\$got" = "\$VC" \] || die ' "$TUC_REPO/.forgejo/module-ci.sh" || ! grep -q '^log "done: ' "$TUC_REPO/.forgejo/module-ci.sh" \
    || ! grep -q '^api() {' "$MW/m.sh"; then
    ko "release mirror sync: the feed check, the done line or api() not found in module-ci.sh"
  else
    mw_run 0; _rc=$?
    if [ "$_rc" = 0 ] && [ "$(cat "$MW/calls")" = "$_mw_post" ] && grep -q 'release finished' "$MW/err"; then
      ok "release mirror sync: one sync request for the push mirrors after the feed check"
    else ko "release mirror sync: request (rc=$_rc): $(tr '\n' ';' < "$MW/calls") $(tail -n 1 "$MW/err")"; fi
    mw_run 22; _rc=$?
    if [ "$_rc" = 0 ] && [ "$(cat "$MW/calls")" = "$_mw_post" ] && grep -q 'release finished' "$MW/err" \
      && grep -q '^==> warning: the push mirror sync request failed' "$MW/err"; then
      ok "release mirror sync: a failed sync request logs a warning, the release still ends with exit 0"
    else ko "release mirror sync: failed request (rc=$_rc): $(tr '\n' ';' < "$MW/calls") $(tail -n 1 "$MW/err")"; fi
  fi
else
  skip "release mirror sync (host-only: needs bash)"
fi


# release step: the Release step's own curl of module-ci.sh runs without any secret of the step in
# its environment; module-ci.sh (bash) still gets them. Real: the step's run block, cut from the
# workflow; stubbed: curl and bash, which record the secret names in their environment.
SW="$TUC_WORK/release-step"; rm -rf "$SW"; mkdir -p "$SW/bin"
awk '/- name: Release/ { r = 1; next }
     r && !on && /^ *run: \|/ { match($0, /^ */); ind = RLENGTH + 2; on = 1; next }
     on && /^ *$/ { print ""; next }
     on { if (match($0, /^ */) && RLENGTH >= ind) { print substr($0, ind + 1); next } exit }' "$TUC_REPO/.forgejo/workflows/module-release.yml" > "$SW/step.sh"
for t in curl bash; do
    printf '#!/bin/sh\necho "%s=$(env | grep -oE "^(RELEASE_TOKEN|RELEASE_SIGN_KEY|FORGEJO_TOKEN|GITHUB_TOKEN)=" | tr -d = | sort | tr "\\n" ,)" >> "%s"\n' "$t" "$SW/calls" > "$SW/bin/$t"
    chmod 755 "$SW/bin/$t"
done
: > "$SW/calls"
(cd "$SW" && env PATH="$SW/bin:$PATH" RELEASE_TOKEN="$(printf 'fixture-%s' release_token)" RELEASE_SIGN_KEY="$(printf 'fixture-%s' release_sign_key)" FORGEJO_TOKEN="$(printf 'fixture-%s' forgejo_token)" GITHUB_TOKEN="$(printf 'fixture-%s' github_token)" SERVER_URL=https://forge.invalid REPOSITORY=example/mod BASE_SHA=0 RUN_NUMBER=7 sh step.sh) > "$SW/err" 2>&1
SW_GOT="$(tr '\n' ' ' < "$SW/calls")"
if [ "$SW_GOT" = "curl= bash=FORGEJO_TOKEN,GITHUB_TOKEN,RELEASE_SIGN_KEY,RELEASE_TOKEN, " ]; then
    ok "release step: its curl of module-ci.sh runs without RELEASE_TOKEN, RELEASE_SIGN_KEY, FORGEJO_TOKEN, GITHUB_TOKEN in its environment, module-ci.sh gets them"
else
    ko "release step: its curl of module-ci.sh runs without RELEASE_TOKEN, RELEASE_SIGN_KEY, FORGEJO_TOKEN, GITHUB_TOKEN in its environment, module-ci.sh gets them: got $SW_GOT $(tail -n 1 "$SW/err")"
fi

if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1; then
  # release env: an environment entry whose name is no shell identifier stays exported in bash and
  # reaches every child; release mode must drop it. Real: the start block cut from module-ci.sh, then a
  # child (env) that records its environment.
  XW="$TUC_WORK/release-xenv"; rm -rf "$XW"; mkdir -p "$XW"
  { echo 'set -euo pipefail'; sed -n '/^# bash hands environment entries whose names are no shell identifier/,/^fi$/p' "$TUC_REPO/.forgejo/module-ci.sh"; echo 'env > "$XENV_OUT"'; } > "$XW/x.sh"
  if (cd "$XW" && env 'X-TOKEN=fixture' 'A.B-TOKEN=fixture' XENV_OUT="$XW/env" bash "$XW/x.sh" release) > "$XW/err" 2>&1 && grep -q '^XENV_OUT=' "$XW/env" && ! grep -q -e '^X-TOKEN=' -e '^A\.B-TOKEN=' "$XW/env"; then
      ok "release env: an environment entry whose name is no shell identifier (X-TOKEN=..., A.B-TOKEN=...) reaches no child of release mode, the other variables do"
  else
      ko "release env: an environment entry whose name is no shell identifier (X-TOKEN=..., A.B-TOKEN=...) reaches no child of release mode, the other variables do: $(grep -c -e '^X-TOKEN=' -e '^A\.B-TOKEN=' "$XW/env" 2>/dev/null) in the child, $(tail -n 1 "$XW/err")"
  fi
fi

# -- release token (module-ci.sh release): the token is a shell variable of the script only; no
# child (curl, git, python3, unzip) carries it in its environment. Real: the statements from the
# RELEASE_TOKEN check through git_auth(), cut from .forgejo/module-ci.sh; stubbed: curl and git,
# which record whether RELEASE_TOKEN is in their environment.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1; then
  EW="$TUC_WORK"/release-env; mkdir -p "$EW/bin"
  {
    echo 'set -euo pipefail'
    echo 'SERVER_URL=https://forge.invalid REPOSITORY=example/mod'
    awk '/^: "\$\{RELEASE_TOKEN:\?\}"/ { on = 1 } on { print } on && /^git_auth\(\) \{/ { g = 1 } g && /^}$/ { exit }' \
      "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'api GET /releases > /dev/null'
    echo 'git_auth version > /dev/null'
  } > "$EW/env.sh"
  for t in curl git; do
    printf '#!/bin/sh\nif [ -n "${RELEASE_TOKEN+x}${RELEASE_SIGN_KEY+x}${FORGEJO_TOKEN+x}${GITHUB_TOKEN+x}" ]; then echo "%s secret-in-env"; else echo "%s clean"; fi >> "%s"\n' "$t" "$t" "$EW/calls" > "$EW/bin/$t"
    chmod 755 "$EW/bin/$t"
  done
  : > "$EW/calls"
  if ! grep -q '^git_auth() {' "$EW/env.sh" || ! grep -q '^api() {' "$EW/env.sh"; then
    ko "release token: RELEASE_TOKEN check, api() or git_auth() not found in module-ci.sh"
  elif env PATH="$EW/bin:$PATH" TMPDIR="$EW" FORGEJO_TOKEN="$(printf 'fixture-%s' forge)" GITHUB_TOKEN="$(printf 'fixture-%s' gh)" RELEASE_TOKEN=fixture-token RELEASE_SIGN_KEY=fixture-key RUN_NUMBER=7 bash "$EW/env.sh" > "$EW/err" 2>&1 \
    && [ "$(sort "$EW/calls" | tr '\n' ' ')" = "curl clean git clean " ]; then
    ok "release token: curl and git run without RELEASE_TOKEN, RELEASE_SIGN_KEY, FORGEJO_TOKEN or GITHUB_TOKEN in their environment"
  else
    ko "release token: in a child's environment: $(tr '\n' ' ' < "$EW/calls") $(tail -n 1 "$EW/err")"
  fi
  # no signing key: the release stops before any forge call (no draft, no tag)
  : > "$EW/calls"
  if grep -q '^: "\${RELEASE_SIGN_KEY:?' "$EW/env.sh" \
    && ! env PATH="$EW/bin:$PATH" TMPDIR="$EW" RELEASE_TOKEN=fixture-token RUN_NUMBER=7 bash "$EW/env.sh" > "$EW/err" 2>&1 \
    && [ ! -s "$EW/calls" ] && grep -q 'release signing key is missing' "$EW/err"; then
    ok "release signing: no signing key stops the release before any forge call"
  else
    ko "release signing: a missing key did not stop the release: $(tr '\n' ' ' < "$EW/calls") $(tail -n 1 "$EW/err")"
  fi
else
  skip "release token environment (host-only: needs bash)"
fi

# -- release signing (module-ci.sh release): the zip gets a detached Ed25519 signature made with the key
# from RELEASE_SIGN_KEY (one-line base64 of a PEM), checked against the public key of the released
# commit; the key file is gone afterwards and openssl never has the key in its environment; a key that
# does not match the committed public key, or is no base64, stops the release. Real: log/die and the
# statements from SIG_NAME= to the "signed" log line, cut from .forgejo/module-ci.sh; run in a fixture
# repo with throwaway keys made here; openssl is wrapped to record its environment.
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v git >/dev/null 2>&1 \
  && command -v openssl >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1 \
  && openssl genpkey -algorithm ed25519 -out "$TUC_WORK/sig-probe.pem" >/dev/null 2>&1; then
  SW="$TUC_WORK"/release-sign; mkdir -p "$SW/bin" "$SW/repo" "$SW/auth"
  {
    echo 'set -euo pipefail'
    echo 'REL=$1 ZIP=$1/Mod-v1-ci9.zip ZIP_NAME=Mod-v1-ci9.zip AUTH_DIR=$2 SRC_SHA=$3 SIGN_PUB=release-signing.pub'
    echo 'RELEASE_SIGN_KEY=$(cat "$4"); export -n RELEASE_SIGN_KEY'
    sed -n '/^log() {/p; /^die() {/p' "$TUC_REPO/.forgejo/module-ci.sh"
    sed -n '/^SIG_NAME="\$ZIP_NAME.sig"$/,/^log "signed \$SIG_NAME"$/p' "$TUC_REPO/.forgejo/module-ci.sh"
  } > "$SW/sign.sh"
  _real_openssl=$(command -v openssl)
  printf '#!/bin/sh\nif [ -n "${RELEASE_SIGN_KEY+x}" ]; then echo "openssl key-in-env" >> "%s"; else echo "openssl clean" >> "%s"; fi\nexec "%s" "$@"\n' \
    "$SW/calls" "$SW/calls" "$_real_openssl" > "$SW/bin/openssl"
  chmod 755 "$SW/bin/openssl"
  openssl genpkey -algorithm ed25519 -out "$SW/key.pem" 2>/dev/null && openssl pkey -in "$SW/key.pem" -pubout -out "$SW/repo/release-signing.pub" \
    && openssl genpkey -algorithm ed25519 -out "$SW/other.pem" 2>/dev/null
  base64 < "$SW/key.pem" | tr -d '\n' > "$SW/key.b64"; base64 < "$SW/other.pem" | tr -d '\n' > "$SW/other.b64"
  printf 'not base64 !!\n' > "$SW/bad.b64"
  (cd "$SW/repo" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm pub) > /dev/null 2>&1
  _sw_sha=$(git -C "$SW/repo" rev-parse HEAD 2>/dev/null)
  # sw_run <key file>: a fresh zip and output dir; the cut statements run in the fixture repo
  sw_run() {
    rm -rf "$SW/out" "$SW/auth"; mkdir -p "$SW/out" "$SW/auth"; : > "$SW/calls"
    head -c 4096 /dev/urandom > "$SW/out/Mod-v1-ci9.zip"
    (cd "$SW/repo" && env PATH="$SW/bin:$PATH" bash "$SW/sign.sh" "$SW/out" "$SW/auth" "$_sw_sha" "$1") > "$SW/err" 2>&1
  }
  if ! grep -q '^SIG_NAME=' "$SW/sign.sh" || ! grep -q '^log "signed' "$SW/sign.sh" || [ -z "$_sw_sha" ]; then
    ko "release signing: SIG_NAME=/signed statements not found in module-ci.sh, or no fixture repo"
  else
    if sw_run "$SW/key.b64" \
      && "$_real_openssl" pkeyutl -verify -rawin -pubin -inkey "$SW/repo/release-signing.pub" -in "$SW/out/Mod-v1-ci9.zip" \
        -sigfile "$SW/out/Mod-v1-ci9.zip.sig" > /dev/null 2>&1 \
      && [ -z "$(ls -A "$SW/auth")" ] && ! grep -q 'key-in-env' "$SW/calls" && grep -q 'openssl clean' "$SW/calls"; then
      ok "release signing: the zip's signature verifies with the committed public key, key file removed, key not in openssl's environment"
    else ko "release signing: good key: $(tr '\n' ' ' < "$SW/calls") $(tail -n 2 "$SW/err" | tr '\n' ' ') auth: $(ls -A "$SW/auth" | tr '\n' ' ')"; fi
    if ! sw_run "$SW/other.b64" && grep -q 'does not verify with release-signing.pub' "$SW/err" && [ -z "$(ls -A "$SW/auth")" ]; then
      ok "release signing: a key that does not match the committed public key stops the release"
    else ko "release signing: other key not refused: $(tail -n 2 "$SW/err" | tr '\n' ' ')"; fi
    if ! sw_run "$SW/bad.b64" && grep -q 'not base64\|signing failed' "$SW/err" && [ -z "$(ls -A "$SW/auth")" ]; then
      ok "release signing: a key that is not base64 stops the release"
    else ko "release signing: bad key not refused: $(tail -n 2 "$SW/err" | tr '\n' ' ')"; fi
  fi
else
  skip "release signing (host-only: needs bash, git, base64 and an openssl with Ed25519)"
fi

# -- release signature upload (module-ci.sh release): the .sig is uploaded next to the zip, downloaded
# back and compared before the publish; one that comes back different stops the release. Real: log/die/
# jget/api and the statements from SIG_ID= to the back.sig compare, cut from .forgejo/module-ci.sh (which
# must come before the publish PATCH); stubbed: curl (fake forge at https://forge.invalid).
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1; then
  UW="$TUC_WORK"/release-sigup; mkdir -p "$UW/bin"
  {
    echo 'set -euo pipefail'
    echo 'API=https://forge.invalid/api/v1/repos/example/mod RELEASE_ID=7 REL=$1 SIG_NAME=Mod-v1-ci9.zip.sig'
    echo 'AUTH_DIR=$(mktemp -d) AUTH_H=$AUTH_DIR/header; : > "$AUTH_H"'
    sed -n '/^log() {/p; /^die() {/p; /^jget() {/,/^print(d)/p; /^api() {/,/^}/p' "$TUC_REPO/.forgejo/module-ci.sh"
    sed -n '/^SIG_ID="\$(api POST/,/^cmp -s "\$REL\/back.sig"/p' "$TUC_REPO/.forgejo/module-ci.sh"
    echo 'echo "compared ok"'
  } > "$UW/up.sh"
  # fake curl: POST answers an asset id, GET of the asset its download URL, a download (-o) writes
  # $SIG_BACK into the file; every call is logged as "METHOD URL"
  cat > "$UW/bin/curl" <<EOF
#!/bin/sh
m=GET; p=; o=; for a in "\$@"; do [ "\$p" = -X ] && m=\$a; [ "\$p" = -o ] && o=\$a; p=\$a; u=\$a; done
echo "\$m \$u" >> "$UW/calls"
if [ -n "\$o" ]; then printf '%s' "\$SIG_BACK" > "\$o"; exit 0; fi
case "\$m" in
  POST) printf '{"id": 9}' ;;
  GET) printf '{"browser_download_url": "https://forge.invalid/dl/Mod-v1-ci9.zip.sig"}' ;;
esac
EOF
  chmod 755 "$UW/bin/curl"
  printf 'sig-bytes' > "$UW/Mod-v1-ci9.zip.sig"
  _up_cmp=$(grep -n '^cmp -s "\$REL/back.sig"' "$TUC_REPO/.forgejo/module-ci.sh" | cut -d: -f1)
  _up_pub=$(grep -n '^api PATCH "/releases/\$RELEASE_ID"' "$TUC_REPO/.forgejo/module-ci.sh" | cut -d: -f1)
  if ! grep -q '^SIG_ID=' "$UW/up.sh" || ! grep -q '^cmp -s "\$REL/back.sig"' "$UW/up.sh" || [ -z "$_up_pub" ] \
    || [ "${_up_cmp:-0}" -ge "$_up_pub" ]; then
    ko "release signature upload: SIG_ID=/back.sig statements not found before the publish PATCH in module-ci.sh"
  else
    : > "$UW/calls"
    if env PATH="$UW/bin:$PATH" TMPDIR="$UW" SIG_BACK=sig-bytes bash "$UW/up.sh" "$UW" > "$UW/err" 2>&1 \
      && grep -q 'compared ok' "$UW/err" && grep -q '^POST https://forge.invalid/api/v1/repos/example/mod/releases/7/assets?name=Mod-v1-ci9.zip.sig' "$UW/calls"; then
      ok "release signature upload: the .sig is uploaded as its own asset and comes back the same"
    else ko "release signature upload: good round trip: $(tr '\n' ';' < "$UW/calls") $(tail -n 1 "$UW/err")"; fi
    : > "$UW/calls"
    if ! env PATH="$UW/bin:$PATH" TMPDIR="$UW" SIG_BACK=other-bytes bash "$UW/up.sh" "$UW" > "$UW/err" 2>&1 \
      && grep -q 'downloaded signature differs' "$UW/err" && ! grep -q 'compared ok' "$UW/err"; then
      ok "release signature upload: a signature that comes back different stops the release before the publish"
    else ko "release signature upload: different download not refused: $(tail -n 1 "$UW/err")"; fi
  fi
else
  skip "release signature upload (host-only: needs bash and python3)"
fi

# build step (module-ci.sh build): whatever the build user started is killed after the build,
# failed or not. setpriv and chown are stubs: the stub records a kill and never runs it (here the
# test user may well be the build uid, and `kill -9 -- -1` would end this session). It records beside its
# own folder, with no variable but PATH: the arguments in kills, the environment it was started with in
# kill-env; with a file kill-fails there it ends with 1.
if [ "$ASH_ONLY" = 1 ] || ! command -v bash >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    skip "module-ci.sh build step (host-only: needs bash and git)"
else
    BW="$(mktemp -d "$TUC_WORK/case.XXXXXX")"; mkdir -p "$BW/bin"
    cat > "$BW/bin/setpriv" <<'EOF'
#!/bin/sh
case " $* " in
  *" kill "*)
    d=${0%/*}/..
    tr '\0' '\n' < /proc/$$/environ > "$d/kill-env"
    echo "kill-requested $*" >> "$d/kills"
    [ ! -e "$d/kill-fails" ]; exit ;;
esac
while [ $# -gt 0 ]; do case "$1" in --*) shift ;; *) break ;; esac; done
exec "$@"
EOF
    printf '#!/bin/sh\nexit 0\n' > "$BW/bin/chown"
    chmod 755 "$BW/bin/setpriv" "$BW/bin/chown"
    # build_step <ok|failed>: a work tree with this module-ci.sh and a conf whose build() passes or fails
    build_step() {
        _b="$BW/$1"; mkdir -p "$_b/.forgejo"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        if [ "$1" = ok ]; then
            printf 'build() { echo zip > "$OUT/module.zip"; }\n' > "$_b/.forgejo/module-ci.conf"
        else
            printf 'build() { echo "stub build failed" >&2; return 1; }\n' > "$_b/.forgejo/module-ci.conf"
        fi
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        : > "$BW/kills"
        if [ "$(PATH="$BW/bin:$PATH" command -v setpriv)" != "$BW/bin/setpriv" ]; then
            ko "build step $1: setpriv stub not first on PATH, not run"; return
        fi
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$1" = ok ]; then _want=0; [ -f "$_b/.ci-out/module.zip" ] && _res=zip || _res=missing
        else _want=1; grep -q "stub build failed" "$_b/out.log" && _res=stub-failure || _res=missing; fi
        if [ "$([ "$_rc" = 0 ] && echo 0 || echo 1)" = "$_want" ] && [ "$_res" != missing ] \
            && ! grep -q "unbound variable" "$_b/out.log" && grep -q 'kill-requested .*--reuid=1000 .*kill -9 -- -1' "$BW/kills"; then
            ok "module-ci.sh build step $1: exit as expected, build user's processes killed"
        else
            ko "module-ci.sh build step $1 (rc=$_rc, $_res, kills: $(grep -c kill-requested "$BW/kills")): $(tail -n 2 "$_b/out.log" | tr '\n' ' ')"
        fi
    }
    build_step ok
    build_step failed
    # kill_step <env|fails>: the process that kills runs as the build user, so what the build left running
    # can read its environment until it is ended: nothing of the step (the forge's automatic token) is in it.
    # A kill that fails stops the step. (_ is what bash itself adds for a command, its path.)
    kill_step() {
        _b="$BW/end-$1"; mkdir -p "$_b/.forgejo"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'build() { echo zip > "$OUT/module.zip"; }\n' > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        : > "$BW/kills"; : > "$BW/kill-env"; [ "$1" = env ] || : > "$BW/kill-fails"
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" \
            FORGEJO_TOKEN=fixture-a GITHUB_TOKEN=fixture-b X-FIXTURE=fixture-c bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        rm -f "$BW/kill-fails"
        _names=$(grep -v -e '^PATH=' -e '^_=' "$BW/kill-env" | cut -d= -f1 | tr '\n' ' ')
        if [ "$1" = env ]; then
            if [ "$_rc" = 0 ] && grep -q -x -F "PATH=$BW/bin:$PATH" "$BW/kill-env" && [ -z "$_names" ]; then
                ok "module-ci.sh build step: the kill of the build user gets no variable but PATH"
            else ko "module-ci.sh build step: the kill of the build user gets no variable but PATH (rc=$_rc): $(printf '%.120s' "$_names")"; fi
        elif [ "$_rc" != 0 ] && [ -s "$BW/kills" ]; then
            ok "module-ci.sh build step: a kill that fails stops the step"
        else ko "module-ci.sh build step: a kill that fails stops the step (rc=$_rc): $(tail -n 1 "$_b/out.log")"; fi
    }
    kill_step env
    kill_step fails
    # link_step <case>: the build leaves a link in .ci-out (or .ci-out itself is one); root must
    # neither write through it nor read through it into the release text (5c0a1d7)
    link_step() {
        _b="$BW/link-$1"; mkdir -p "$_b/.forgejo"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'victim\n' > "$BW/victim-$1"; printf 'private-line\n' > "$BW/secret-$1"
        case "$1" in
            desc) _plant="ln -s '$BW/victim-$1' \"\$OUT/desc\"" ;;
            upstream-desc) _plant="ln -s '$BW/secret-$1' \"\$OUT/upstream-desc\"" ;;
            out) _plant="mv \"\$OUT\" \"\$OUT.real\" && ln -s \"\$OUT.real\" \"\$OUT\"" ;;
            hardlink-desc) _plant="ln '$BW/victim-$1' \"\$OUT/desc\"" ;;
            hardlink-upstream-desc) _plant="ln '$BW/secret-$1' \"\$OUT/upstream-desc\"" ;;
        esac
        printf 'build() { echo zip > "$OUT/module.zip"; %s; }\n' "$_plant" > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        _desc=$(cat "$_b/.ci-out/desc" "$_b/.ci-out.real/desc" 2>/dev/null)
        if [ "$_rc" != 0 ] && grep -q 'is not a' "$_b/out.log" && [ "$(cat "$BW/victim-$1")" = victim ] \
            && [ "$_desc" != private-line ]; then
            ok "module-ci.sh build step: a link in .ci-out ($1) stops the build, nothing read or written through it"
        else
            ko "module-ci.sh build step link $1 (rc=$_rc, victim: $(cat "$BW/victim-$1"), desc: $_desc): $(tail -n 1 "$_b/out.log")"
        fi
    }
    link_step desc
    link_step upstream-desc
    link_step out
    link_step hardlink-desc
    link_step hardlink-upstream-desc
    # desc_step: only a project that takes a finished zip (prebuilt) names its source itself; what the build
    # of any other one leaves in that file is not for the release text
    desc_step() {
        _b="$BW/desc"; mkdir -p "$_b/.forgejo"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'build() { echo zip > "$OUT/module.zip"; echo "text of the build" > "$OUT/upstream-desc"; }\n' > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$_rc" = 0 ] && [ -f "$_b/.ci-out/desc" ] && ! grep -q . "$_b/.ci-out/desc"; then
            ok "module-ci.sh build step: a source note of the build stays out of the release text"
        else ko "module-ci.sh build step: a source note of the build stays out of the release text (rc=$_rc): $(cat "$_b/.ci-out/desc" 2>/dev/null)"; fi
    }
    desc_step
    # fc_step <env|path|none>: the runner makes the step's file-command files (GITHUB_ENV,
    # GITHUB_PATH, ...) writable by everyone and applies them to the next step, the Release step
    # with the secrets. A build that writes one stops the build; during the build none is writable
    # by group or others (here the build user is the file owner, so only the check can stop it).
    fc_step() {
        _b="$BW/fc-$1"; _a="$BW/fc-$1-act"; mkdir -p "$_b/.forgejo" "$_a" "$BW/fc-$1-tmp"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        for _f in envs.txt pathcmd.txt outputcmd.txt statecmd.txt SUMMARY.md; do : > "$_a/$_f"; chmod 666 "$_a/$_f"; done
        case "$1" in
            env) _plant="echo BASH_ENV=/planted.sh >> '$_a/envs.txt'" ;;
            path) _plant="echo /planted-bin >> '$_a/pathcmd.txt'" ;;
            none) _plant="stat -c '%a %n' '$_a'/* > \"\$OUT/modes\"" ;;
        esac
        printf 'build() { echo zip > "$OUT/module.zip"; %s; }\n' "$_plant" > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        if [ "$(PATH="$BW/bin:$PATH" command -v setpriv)" != "$BW/bin/setpriv" ]; then
            ko "build step fc $1: setpriv stub not first on PATH, not run"; return
        fi
        _rc=0; : > "$BW/kills"
        (cd "$_b" && env PATH="$BW/bin:$PATH" TMPDIR="$BW/fc-$1-tmp" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" GITHUB_ENV="$_a/envs.txt" GITHUB_PATH="$_a/pathcmd.txt" \
            GITHUB_OUTPUT="$_a/outputcmd.txt" GITHUB_STATE="$_a/statecmd.txt" GITHUB_STEP_SUMMARY="$_a/SUMMARY.md" \
            bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$1" = none ]; then
            if [ "$_rc" = 0 ] && [ "$(grep -c . "$_b/.ci-out/modes" 2>/dev/null)" = 5 ] && ! grep -v -q '^644 ' "$_b/.ci-out/modes" \
                && grep -q '^==> file-command files locked for the build: GITHUB_ENV=644 GITHUB_PATH=644 GITHUB_OUTPUT=644 GITHUB_STATE=644 GITHUB_STEP_SUMMARY=644$' "$_b/out.log"; then
                ok "module-ci.sh build step: the step's file-command files are not writable by group or others during the build"
            else
                ko "module-ci.sh build step: file-command files during the build (rc=$_rc): $(tr '\n' ' ' < "$_b/.ci-out/modes" 2>/dev/null) $(tail -n 1 "$_b/out.log")"
            fi
        elif [ "$_rc" != 0 ] && grep -q 'the build changed GITHUB_' "$_b/out.log" \
            && grep -q 'kill-requested .*--reuid=1000 .*kill -9 -- -1' "$BW/kills"; then
            ok "module-ci.sh build step: a build that writes the step's file-command file ($1) stops the build"
        else
            ko "module-ci.sh build step: a build that writes the step's file-command file ($1) (rc=$_rc): $(tail -n 1 "$_b/out.log")"
        fi
    }
    fc_step env
    fc_step path
    fc_step none
    # suite_step <passes|fails>: this repo's own module-ci.conf (without the upstream check, so
    # nothing is fetched); the tree's tests/run.sh is a stub that passes or fails. A failing suite
    # must stop the build before a zip exists.
    suite_step() {
        _b="$BW/suite-$1"; mkdir -p "$_b/.forgejo" "$_b/tests"
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        sed 's/^UPSTREAM_URL=.*/UPSTREAM_URL=/' "$TUC_REPO/.forgejo/module-ci.conf" > "$_b/.forgejo/module-ci.conf"
        (cd "$TUC_REPO" && cp -R META-INF sh webroot customize.sh module.prop post-fs-data.sh service.sh uninstall.sh \
            trust-user-certs.png "$_b/") || { ko "release build suite $1: pack files could not be copied"; return; }
        [ -f "$TUC_REPO/action.sh" ] && cp "$TUC_REPO/action.sh" "$_b/"
        if [ "$1" = passes ]; then _x=0; else _x=1; fi
        printf 'echo "stub suite ran"\nexit %s\n' "$_x" > "$_b/tests/run.sh"
        (cd "$_b" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm t) > /dev/null 2>&1
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$1" = passes ] && [ "$_rc" = 0 ] && [ -f "$_b/.ci-out/module.zip" ] && grep -q 'stub suite ran' "$_b/out.log"; then
            ok "release build: a passing suite, then the zip"
        elif [ "$1" = fails ] && [ "$_rc" != 0 ] && [ ! -e "$_b/.ci-out/module.zip" ] && grep -q 'stub suite ran' "$_b/out.log"; then
            ok "release build: a failing suite stops the build before the zip"
        else
            ko "release build suite $1 (rc=$_rc, zip: $([ -e "$_b/.ci-out/module.zip" ] && echo yes || echo no)): $(tail -n 2 "$_b/out.log" | tr '\n' ' ')"
        fi
    }
    # upstream_step <unmerged|merged>: the conf names a local upstream repo (nothing is fetched from
    # the network) whose main has a commit the dispatched commit lacks, or none. Unmerged upstream
    # commits stop the build before build() runs; nothing is merged, bundled or recorded as a source
    # sha either way, and main stays the dispatched commit.
    upstream_step() {
        _b="$BW/upstream-$1"; _u="$BW/upstream-$1-repo"; mkdir -p "$_b/.forgejo" "$_u"
        (cd "$_u" && git init -q -b main && printf 'up 1\n' > up && git add -A \
            && git -c user.name=t -c user.email=t@example.invalid commit -qm up1) > /dev/null 2>&1
        cp "$TUC_REPO/.forgejo/module-ci.sh" "$_b/.forgejo/"
        printf 'UPSTREAM_URL=%s\nUPSTREAM_BRANCH=main\nbuild() { echo built > "$OUT/build-ran"; echo zip > "$OUT/module.zip"; }\n' \
            "$_u" > "$_b/.forgejo/module-ci.conf"
        (cd "$_b" && git init -q && git fetch -q "$_u" main && git checkout -q -B main FETCH_HEAD && git add -A \
            && git -c user.name=t -c user.email=t@example.invalid commit -qm fork) > /dev/null 2>&1
        if [ "$1" = unmerged ]; then
            (cd "$_u" && printf 'up 2\n' > up && git -c user.name=t -c user.email=t@example.invalid commit -qam up2) > /dev/null 2>&1
        fi
        _base=$(git -C "$_b" rev-parse HEAD); _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$_base" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        _head=$(git -C "$_b" rev-parse HEAD)
        if [ "$1" = unmerged ] && [ "$_rc" != 0 ] && [ ! -e "$_b/.ci-out/build-ran" ] && [ "$_head" = "$_base" ] \
            && [ ! -e "$_b/.ci-out/merge.bundle" ] \
            && grep -q 'upstream has new commits: merge and review them in main first' "$_b/out.log"; then
            ok "release build: unmerged upstream commits stop the build, nothing merged or built"
        elif [ "$1" = merged ] && [ "$_rc" = 0 ] && [ -f "$_b/.ci-out/module.zip" ] && [ "$_head" = "$_base" ] \
            && [ ! -e "$_b/.ci-out/merge.bundle" ] && [ ! -e "$_b/.ci-out/src" ]; then
            ok "release build: upstream already in main, the dispatched commit is built as it is"
        else
            ko "release build upstream $1 (rc=$_rc, head moved: $([ "$_head" = "$_base" ] && echo no || echo yes), built: $([ -e "$_b/.ci-out/build-ran" ] && echo yes || echo no)): $(tail -n 2 "$_b/out.log" | tr '\n' ' ')"
        fi
    }
    upstream_step unmerged
    upstream_step merged
    if command -v zip >/dev/null 2>&1; then
        suite_step passes
        suite_step fails
    else
        skip "release build suite gate (no zip)"
    fi
fi

# the job builds the dispatched commit even when main has moved since: the steps whose run text
# clones or calls `module-ci.sh build` run against a local bare repo whose main has a commit after
# BASE_SHA. The fixture's .forgejo/module-ci.sh is a marker script that records which commit's copy
# ran; the real pipeline is never reachable from here. Run blocks are read without PyYAML.
wf_dispatched() {
  _wf=$TUC_WORK/workflow
  mkdir -p "$_wf/job" "$_wf/forge/owner" "$_wf/seed/.forgejo" || return 1
  git init -q --bare "$_wf/forge/owner/repo.git" && git init -q "$_wf/seed" || return 1
  for _c in dispatched later-on-main; do
    printf '#!/bin/sh\necho "%s $*" >> "$MARKER_LOG"\n' "$_c" > "$_wf/seed/.forgejo/module-ci.sh"
    (cd "$_wf/seed" && git add -A && git -c user.name=t -c user.email=t@example.invalid commit -qm "$_c") || return 1
    [ "$_c" = dispatched ] && _base=$(git -C "$_wf/seed" rev-parse HEAD)
  done
  git -C "$_wf/seed" push -q "$_wf/forge/owner/repo.git" HEAD:refs/heads/main || return 1
  python3 -I - "$TUC_REPO/.forgejo/workflows/module-release.yml" > "$_wf/steps.sh" <<'PY'
import re, sys
steps, cur = [], None
for l in open(sys.argv[1]).read().split("\n"):
    if re.match(r"^      - name:", l):
        cur = {"run": [], "in": False}; steps.append(cur); continue
    if cur is None:
        continue
    if re.match(r"^        run: \|\s*$", l):
        cur["in"] = True; continue
    m = re.match(r"^        run: (.+)$", l)
    if m:
        cur["run"].append(m.group(1)); continue
    if cur["in"]:
        if l.startswith("          ") or not l.strip():
            cur["run"].append(l[10:])
        else:
            cur["in"] = False
for st in steps:
    text = "\n".join(st["run"])
    if "git clone" in text or "module-ci.sh build" in text:
        print("(\n" + text + "\n)")
PY
  : > "$_wf/marker.log"
  (cd "$_wf/job" && env SERVER_URL="file://$_wf/forge" REPOSITORY=owner/repo BASE_SHA="$_base" \
    MARKER_LOG="$_wf/marker.log" sh "$_wf/steps.sh") > "$_wf/out.log" 2>&1 || { tail -n 2 "$_wf/out.log"; return 1; }
  [ "$(git -C "$_wf/job/src" rev-parse HEAD)" = "$_base" ] && [ "$(cat "$_wf/marker.log")" = "dispatched build src" ] \
    || { echo "     ran: $(tr '\n' ';' < "$_wf/marker.log")"; return 1; }
}
if [ "$ASH_ONLY" != 1 ] && command -v python3 >/dev/null 2>&1 && command -v git >/dev/null 2>&1; then
  if wf_dispatched; then ok "workflow: checkout and build use the dispatched commit after main moved"; else ko "workflow: checkout and build use the dispatched commit after main moved"; fi
else
  skip "workflow dispatched-commit check (host-only: needs python3 and git)"
fi

# -- release against a forge that refuses, loses or delays answers (module-ci.sh release). Real: the whole
# release mode of .forgejo/module-ci.sh, run as the Release step runs it, with git, openssl and python3, in a
# fixture repository. Stand-ins: curl (with a small forge behind it), sleep and `date +%s`; git is wrapped to
# record its arguments. Nothing is fetched or published.
# The forge answers as Forgejo 17 does (services/release/release.go, routers/api/v1/repo/release*.go, tag.go):
#   - a publish makes the git tag first (one that exists stays where it is) and stores the release afterwards;
#     its own 500 comes when it has given up; behind a 502/504 of a proxy or a lost answer it may go on
#   - DELETE of a release leaves its git tag; it waits for a publish that is still being stored
#   - DELETE of a tag is refused with 409 while a release, a draft too, holds it
#   - the release list has drafts too (for a token that may write), the newest first, in pages (30, at most 50);
#     the target of a release is what it was made with: a branch name or a commit
# curl repeats as the real one does (src/tool_operate.c): --retry only for 408, 429, 500, 502, 503, 504 and
# timeouts, a refused connection with --retry-connrefused, the rest with --retry-all-errors; what a refused try
# wrote to standard output stays there, what it wrote to an -o file is thrown away.
# Time is a counter: only sleep and the waits inside curl move it on, `date +%s` shows it. A wait measured with
# bash's SECONDS does not end here.
RF_ROWS="release with a forge in trouble"
if [ "$ASH_ONLY" != 1 ] && command -v bash >/dev/null 2>&1 && command -v python3 >/dev/null 2>&1 \
  && command -v git >/dev/null 2>&1 && command -v unzip >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1 \
  && command -v timeout >/dev/null 2>&1 \
  && command -v openssl >/dev/null 2>&1 && openssl genpkey -algorithm ed25519 -out "$TUC_WORK/forge-probe.pem" >/dev/null 2>&1; then
  RF="$TUC_WORK"/release-forge; mkdir -p "$RF/bin" "$RF/base/forge/owner" "$RF/base/job/src/.ci-out" "$RF/base/job/tmp"
  cat > "$RF/forge.py" <<'PY'
import json, os, re, signal, subprocess, sys, time
D = os.environ["RF_DIR"]; TOKEN = os.environ["RF_EXPECT"]
REPO = D + "/forge/owner/repo.git"; HOST = "https://forge.invalid"; API = "/api/v1/repos/owner/repo"
HTML = b"<html><head><title>Bad Gateway</title></head><body>proxy: no answer from the forge</body></html>\n"
S = json.load(open(D + "/state.json"))

def save():
    with open(D + "/state.new", "w") as f: json.dump(S, f)
    os.rename(D + "/state.new", D + "/state.json")
def git(*a): return subprocess.run([os.environ["RF_GIT"], "-C", REPO, *a], capture_output=True)
def tag_sha(t):
    g = git("rev-parse", "-q", "--verify", "refs/tags/%s^{commit}" % t)
    return g.stdout.decode().strip() if g.returncode == 0 else None
def finish_publish():
    r = S["rel"].get(str(S["pending"]["id"])); S["pending"] = None
    if r and not r["gone"]: r["draft"] = False
def tick(seconds=0):
    S["clock"] += seconds
    p = S["pending"]
    if p and p["at"] is not None and S["clock"] >= p["at"]: finish_publish()
def make_tag(r, commit):
    if tag_sha(r["tag_name"]) is None: git("tag", r["tag_name"], commit)

# what the forge does with a request: (status, body)
def shown(r):
    at = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(1700000000 + int(r.get("created", 0))))
    return dict({k: r[k] for k in ("id", "tag_name", "name", "body", "draft")}, target_commitish=r.get("target", "main"), prerelease=False, created_at=at, published_at=at)
def newest_first(): return sorted((r for r in S["rel"].values() if not r["gone"]), key=lambda r: (-r.get("created", 0), -r["id"]))
def answer(m, path, query, data, form, authed):
    x = re.fullmatch(r"/owner/repo/raw/branch/main/(.+)", path)
    if x:
        g = git("show", "main:" + x[1]); return (200, g.stdout) if g.returncode == 0 else (404, b"Not found.\n")
    x = re.fullmatch(r"/owner/repo/releases/download/([^/]+)/([^/]+)", path)
    if x:
        for r in S["rel"].values():
            if r["tag_name"] == x[1] and not r["gone"] and (authed or not r["draft"]) and x[2] in r["assets"]:
                return 200, open("%s/asset-%s" % (D, r["assets"][x[2]]), "rb").read()
        return 404, b"Not found.\n"
    if not path.startswith(API + "/"): return 404, b"Not found.\n"
    if not authed: return 401, {"message": "token is required"}
    p = path[len(API):]; none = (404, {"message": "The target couldn't be found.", "errors": []})
    if p == "/push_mirrors-sync" and m == "POST": return 200, b""
    if p == "/releases" and m == "GET":
        q = dict(x.split("=", 1) for x in query.split("&") if "=" in x); size = min(int(q.get("limit") or 0) or 30, 50); page = max(int(q.get("page") or 1), 1)
        found = [shown(r) for r in newest_first() if "draft" not in q or r["draft"] == (q["draft"] in ("1", "true"))]
        return 200, found[(page - 1) * size:page * size]
    if p == "/releases/latest" and m == "GET":
        for r in newest_first():
            if not r["draft"]: return 200, shown(r)
        return none
    if p == "/releases" and m == "POST":
        d = json.loads(data)
        if any(r["tag_name"] == d["tag_name"] and not r["gone"] for r in S["rel"].values()): return 409, {"message": "Release has no Tag"}
        S["last"] += 1
        S["rel"][str(S["last"])] = r = {"id": S["last"], "tag_name": d["tag_name"], "name": d["name"], "body": d["body"], "draft": d["draft"], "gone": False, "assets": {},
                                   "target": d.get("target_commitish") or "main", "created": S["clock"]}
        return 201, shown(r)
    x = re.fullmatch(r"/releases/tags/(.+)", p)
    if x and m == "GET":
        for r in S["rel"].values():
            if r["tag_name"] == x[1] and not r["gone"]: return 200, shown(r)
        return none
    x = re.fullmatch(r"/tags/(.+)", p)
    if x and m == "GET":
        s = tag_sha(x[1]); return (200, {"name": x[1], "id": s, "commit": {"sha": s}}) if s else none
    if x and m == "DELETE":
        if any(r["tag_name"] == x[1] and not r["gone"] for r in S["rel"].values()):
            return 409, {"message": "a tag attached to a release cannot be deleted directly"}
        return (204, b"") if git("tag", "-d", x[1]).returncode == 0 else none
    x = re.fullmatch(r"/releases/(\d+)(/assets(?:/(\d+))?)?", p)
    r = S["rel"].get(x[1]) if x else None
    if not r: return none
    if S["pending"] and S["pending"]["id"] == r["id"] and m == "DELETE":
        if S["pending"]["at"] is not None: S["clock"] = max(S["clock"], S["pending"]["at"])
        finish_publish()
    if r["gone"]: return none
    if x[2] and m == "POST":
        S["last"] += 1; name = re.search(r"(?:^|&)name=([^&]+)", query)[1]
        with open("%s/asset-%d" % (D, S["last"]), "wb") as f: f.write(form)
        r["assets"][name] = S["last"]; return 201, {"id": S["last"], "name": name}
    if x[2] and m == "GET":
        for name, i in r["assets"].items():
            if str(i) == x[3]: return 200, {"id": i, "name": name, "browser_download_url": "%s/owner/repo/releases/download/%s/%s" % (HOST, r["tag_name"], name)}
        return none
    if m == "DELETE": r["gone"] = True; return 204, b""
    if m == "PATCH":
        d = json.loads(data); r["draft"] = d.get("draft", r["draft"]); r["target"] = d.get("target_commitish") or r.get("target", "main")
        if r["draft"] or tag_sha(r["tag_name"]) is None: r["created"] = S["clock"]
        if not r["draft"]: make_tag(r, d["target_commitish"])
    return 200, shown(r)

# one try of a request: (curl's exit status, HTTP status, body)
def attempt(m, url, data, form, authed, limit):
    tick()
    path, _, query = (url[len(HOST):] if url.startswith(HOST) else url).partition("?")
    p = path[len(API):] if path.startswith(API) else path
    fault = None
    for f in S["faults"]:
        if f["m"] == m and f["n"] != 0 and re.search(f["re"], p) and (f["when"] == "any" or S["asked"]): fault = f; break
    if m == "PATCH": S["asked"] = True
    if S["clock"] < S["away"]: fault = {"n": 1, "kind": "refuse", "do": []}
    kind = fault["kind"] if fault else "ok"
    if fault: fault["n"] -= 1
    code, body = 0, b""
    if fault and m != "GET":
        do = fault["do"]; r = S["rel"].get(p.rsplit("/", 1)[-1])
        for e in do:
            e, _, v = e.partition(":")
            if e == "foreign": git("tag", r["tag_name"], "main~1")
            if e in ("tag", "late"): make_tag(r, json.loads(data)["target_commitish"])
            if e == "late": S["pending"] = {"id": r["id"], "at": None if v == "read" else S["clock"] + int(v)}
            if e == "done": code, body = answer(m, path, query, data, form, authed)
            if e == "away": S["away"] = S["clock"] + int(v)
            if e == "gitaway": os.rename(REPO, REPO + ".away")
    elif kind in ("ok", "half"):
        code, body = answer(m, path, query, data, form, authed)
        if m == "GET" and p.startswith("/releases") and "/assets" not in p and S["pending"] and S["pending"]["at"] is None: finish_publish()
    if not isinstance(body, bytes): body = json.dumps(body).encode()
    rc = 0
    if kind == "text500": code, body = 500, json.dumps({"message": "forge says: database is locked", "url": HOST + "/api/swagger"}).encode()
    elif kind == "html502": code, body = 502, HTML
    elif kind == "html504": code, body = 504, HTML
    elif kind == "empty503": code, body = 503, b""
    elif kind == "html200": code, body = 200, HTML
    elif kind == "half": rc, body = 18, body[:len(body) // 2]
    elif kind == "refuse": rc, code, body = 7, 0, b""
    elif kind in ("noreply", "killed", "jobended"): rc, code, body = 52, 0, b""
    elif kind == "hang": rc, code, body = 28, 0, b""; tick(limit or 10 ** 9)
    with open(D + "/calls", "a") as f: f.write("%s %s %s %s\n" % (m, p + ("?" + query if query else ""), kind if fault else code, S["clock"]))
    save()
    if kind == "jobended": os.kill(int(open(D + "/pid").read()), signal.SIGKILL)
    if kind in ("killed", "jobended"): os.kill(os.getpid(), signal.SIGKILL)
    return rc, code, body

ERR = {7: "Failed to connect to forge.invalid port 443 after 0 ms: Could not connect to server", 18: "end of response with bytes missing",
       28: "Operation timed out with 0 bytes received", 52: "Empty reply from server"}
def curl(args):
    with open(D + "/argv", "a") as f: f.write("curl " + " ".join(args) + "\n")
    flags = set(); opt = {}; headers = []; form = None; urls = []; a = list(args)
    names = {"-X": "request", "-o": "output", "-w": "write-out", "-H": "header", "-d": "data", "-F": "form", "-m": "max-time"}
    valued = {"request", "output", "write-out", "header", "data", "data-binary", "data-raw", "json", "form", "max-time", "connect-timeout",
              "retry", "retry-delay", "retry-max-time", "url"}
    plain = {"silent", "show-error", "location", "fail", "fail-with-body", "retry-all-errors", "retry-connrefused", "remove-on-error"}
    short = {"s": "silent", "S": "show-error", "L": "location", "f": "fail"}
    while a:
        t = a.pop(0)
        if t.startswith("--"): todo = [(t[2:], None)]
        elif t.startswith("-") and len(t) > 1:
            todo = []
            for i, c in enumerate(t[1:], 2):
                if c in short: todo.append((short[c], None))
                elif "-" + c in names: todo.append((names["-" + c], t[i:] or None)); break
                else: todo.append((c, None))
        else: urls.append(t); continue
        for n, v in todo:
            if n in plain: flags.add(n); continue
            if n not in valued: sys.stderr.write("stand-in for curl: option %s is not known here\n" % n); return 2
            if v is None: v = a.pop(0)
            if n == "header": headers += open(v[1:]).read().splitlines() if v[:1] == "@" and v != "@-" else sys.stdin.read().splitlines() if v == "@-" else [v]
            elif n == "form": form = open(v.split("=@", 1)[1].split(";")[0], "rb").read()
            elif n == "url": urls.append(v)
            else: opt[n] = v
    data = None
    for n in ("data", "data-binary", "data-raw", "json"):
        if n in opt:
            v = opt[n]; data = v if v[:1] != "@" or n == "data-raw" else sys.stdin.read() if v == "@-" else open(v[1:]).read()
    m = opt.get("request") or ("POST" if data is not None or form is not None else "GET")
    authed = ("Authorization: token " + TOKEN) in headers
    fails = "fail" in flags or "fail-with-body" in flags
    left = int(opt.get("retry", 0)); pause = float(opt.get("retry-delay", 0)); fixed = pause > 0; pause = pause or 1
    start = S["clock"]; to_file = "output" in opt and opt["output"] != "-"; made = False
    while True:
        rc, code, body = attempt(m, urls[0], data, form, authed, float(opt.get("max-time", 0)))
        if rc == 0 and code >= 400 and fails: rc = 22
        if rc == 22 and "fail-with-body" not in flags: body = b""
        if to_file:
            if body or rc == 0 or made:
                with open(opt["output"], "wb") as f: f.write(body)
                made = True
        else: sys.stdout.buffer.write(body); sys.stdout.buffer.flush()
        if rc and ("silent" not in flags or "show-error" in flags):
            sys.stderr.write("curl: (%d) %s\n" % (rc, ERR.get(rc) or "The requested URL returned error: %d" % code)); sys.stderr.flush()
        again = rc == 28 or (rc in (0, 22) and code in (408, 429, 500, 502, 503, 504)) or (rc == 7 and "retry-connrefused" in flags) or (rc and "retry-all-errors" in flags)
        most = float(opt.get("retry-max-time", 0))
        if not again or left <= 0 or (most and S["clock"] - start >= most): break
        left -= 1; tick(pause); save()
        if not fixed: pause = min(pause * 2, 600)
    if "write-out" in opt: sys.stdout.write(re.sub(r"%\{(http_code|response_code)\}", "%03d" % code, opt["write-out"]).replace("\\n", "\n"))
    if rc and to_file and made and "remove-on-error" in flags: os.unlink(opt["output"])
    return rc

what = sys.argv[1]
if what == "curl": sys.exit(curl(sys.argv[2:]))
if what == "sleep":
    for t in sys.argv[2:]: tick(float(t[:-1]) * {"s": 1, "m": 60, "h": 3600}[t[-1]] if t[-1] in "smh" else float(t))
    save()
if what == "date": print(1700000000 + int(S["clock"]))
if what == "faults":
    S["faults"] = []
    for l in sys.argv[2:]:
        w = l.split(); S["faults"].append({"m": w[0], "re": w[1], "when": w[2], "n": int(w[3]), "kind": w[4], "do": w[5].split(",") if len(w) > 5 else []})
    S["asked"] = False; save()
if what == "end":
    # everything the forge still had to do is done; then what is there
    if os.path.isdir(REPO + ".away"): os.rename(REPO + ".away", REPO)
    with open(D + "/clock", "w") as f: f.write("%d\n" % S["clock"])
    if S["pending"]: finish_publish()
    S["away"] = 0; save()
    with open(D + "/releases", "w") as f:
        for r in S["rel"].values():
            if not r["gone"]: f.write("%s %s\n" % (r["tag_name"], "draft" if r["draft"] else "public"))
    with open(D + "/tags", "w") as f: f.write(git("for-each-ref", "--format=%(refname:short) %(objectname)", "refs/tags").stdout.decode())
    with open(D + "/feed", "w") as f: f.write("%s\n" % json.loads(git("show", "main:.forgejo/update.json").stdout)["version"])
if what == "body":
    print("".join(r["body"] + "\n" for r in S["rel"].values() if r["tag_name"] == sys.argv[2] and not r["gone"]), end="")
PY
  _rf_py=$(command -v python3); _rf_git=$(command -v git); _rf_date=$(command -v date)
  for t in curl sleep; do printf '#!/bin/sh\nexec "%s" -I -S "%s" %s "$@"\n' "$_rf_py" "$RF/forge.py" "$t" > "$RF/bin/$t"; done
  printf '#!/bin/sh\n[ "$*" = +%%s ] && exec "%s" -I -S "%s" date\nexec "%s" "$@"\n' "$_rf_py" "$RF/forge.py" "$_rf_date" > "$RF/bin/date"
  printf '#!/bin/sh\nprintf "git %%s\\n" "$*" >> "$RF_DIR/argv"\nexec "%s" "$@"\n' "$_rf_git" > "$RF/bin/git"
  chmod 755 "$RF/bin/curl" "$RF/bin/sleep" "$RF/bin/date" "$RF/bin/git"
  _rf_tok="$(printf 'fixture-%s-%s' forge 73)"
  # the repository: v1.0-ci8 is the last release, v1.0-ci7 a tag an older run left without a release; one fix since
  rf_fixture() {
    _b=$RF/base; _s=$RF/seed
    openssl genpkey -algorithm ed25519 -out "$RF/key.pem" 2>/dev/null && git init -q --bare "$_b/forge/owner/repo.git" \
      && git init -q "$_s" && mkdir "$_s/.forgejo" && cd "$_s" && git checkout -q -B main || return 1
    openssl pkey -in "$RF/key.pem" -pubout -out release-signing.pub || return 1
    printf 'ZIP_PREFIX=Mod\n' > .forgejo/module-ci.conf
    printf 'id=mod\nversion=v1.0\nversionCode=21\nupdateJson=x\n' > module.prop
    printf '{"version": "v1.0-ci7", "versionCode": 19}\n' > .forgejo/update.json
    _c="git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q"
    git add -A && $_c -m "older work" && git tag v1.0-ci7 || return 1
    printf '{"version": "v1.0-ci8", "versionCode": 20}\n' > .forgejo/update.json
    git add -A && $_c -m "released work" && git tag v1.0-ci8 && echo fix > fix && git add -A && $_c -m "fix the thing" || return 1
    git push -q --tags "$_b/forge/owner/repo.git" HEAD:refs/heads/main && git -C "$_b/forge/owner/repo.git" symbolic-ref HEAD refs/heads/main || return 1
    git rev-parse HEAD > "$RF/sha" && git rev-parse HEAD~1 > "$RF/sha-before" || return 1
    python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z: z.write("module.prop")' "$_b/job/src/.ci-out/module.zip" && echo "fixture" > "$_b/job/src/.ci-out/desc" || return 1
    printf '%s\n' '{"clock": 0, "last": 100, "asked": false, "away": 0, "pending": null, "faults": [], "rel": {"8": {"id": 8, "tag_name": "v1.0-ci8", "name": "Mod v1.0-ci8", "body": "Built.\nversionCode 20\nsha256 x", "draft": false, "gone": false, "assets": {}}}}' > "$_b/state.json"
  }
  # rf_job <dir> <run number> [<fault> ...]: the Release step of one run on the forge in <dir>; its log is
  # <dir>/log.<run number>, its exit status <dir>/rc.<run number>. A fault: METHOD path-pattern any|pub count
  # answer [effect,...]; pub: only after the publish request came; count -1: every time; the answer jobended:
  # the job is ended there as a cancelled one is (SIGKILL, its clean-up does not run). RF_COMMIT: the run's commit
  rf_job() {
    _d=$RF/$1; _n=$2; shift 2
    [ -d "$_d" ] || cp -R "$RF/base" "$_d"
    env RF_DIR="$_d" RF_EXPECT="$_rf_tok" RF_GIT="$_rf_git" python3 -I -S "$RF/forge.py" faults "$@" && : > "$_d/calls" || return 1
    _r=0
    (cd "$_d/job" && env PATH="$RF/bin:$PATH" TMPDIR="$_d/job/tmp" HOME="$_d/job" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
      RF_DIR="$_d" RF_EXPECT="$_rf_tok" RF_GIT="$_rf_git" RELEASE_TOKEN="$_rf_tok" RELEASE_SIGN_KEY="$(base64 < "$RF/key.pem" | tr -d '\n')" \
      SERVER_URL=https://forge.invalid REPOSITORY=owner/repo BASE_SHA="${RF_COMMIT:-$(cat "$RF/sha")}" RUN_NUMBER="$_n" \
      GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$_d/forge/.insteadOf" GIT_CONFIG_VALUE_0=https://forge.invalid/ \
      timeout 60 sh -c 'echo $$ > "$RF_DIR/pid"; exec bash "$@"' sh "$TUC_REPO/.forgejo/module-ci.sh" release src) > "$_d/log.$_n" 2>&1 || _r=$?
    echo "$_r" > "$_d/rc.$_n"; cp "$_d/calls" "$_d/calls.$_n"
    env RF_DIR="$_d" RF_EXPECT="$_rf_tok" RF_GIT="$_rf_git" python3 -I -S "$RF/forge.py" end
  }
  rf_rc() { cat "$RF/$1/rc.${2:-9}"; }
  rf_rel() { sed -n "s/^${2:-v1.0-ci9} //p" "$RF/$1/releases" | grep . || echo none; }
  rf_tag() { sed -n "s/^${2:-v1.0-ci9} //p" "$RF/$1/tags" | grep . || echo none; }
  rf_count() { grep -c "$2" "$RF/$1/calls" || :; }
  # the log after the upload: the lines about the publish and the clean-up
  rf_after() { sed '1,/^==> downloading back /d' "$RF/$1/log.9"; }
  # the log says by its tag or number which release somebody has to look at
  rf_named() { rf_after "$1" | grep -v '^curl: ' | grep -q -w -e 'v1\.0-ci9' -e '101'; }
  # a whole release: exit 0, public, tag at the built commit, main's update.json names it
  rf_whole() { [ "$(rf_rc "$1")" = 0 ] && [ "$(rf_rel "$1")" = public ] && [ "$(rf_tag "$1")" = "$(cat "$RF/sha")" ] && [ "$(cat "$RF/$1/feed")" = v1.0-ci9 ]; }
  # nothing was published: job failed, no such public release, update.json as before
  rf_stopped() { [ "$(rf_rc "$1")" != 0 ] && [ "$(rf_rc "$1")" != 124 ] && [ "$(rf_rel "$1")" != public ] && [ "$(cat "$RF/$1/feed")" = v1.0-ci8 ]; }
  # the release is public and complete at the forge, whatever became of the job
  rf_live() { [ "$(rf_rel "$1")" = public ] && [ "$(rf_tag "$1")" = "$(cat "$RF/sha")" ] && ! grep -q '^DELETE ' "$RF/$1/calls"; }
  # rf_row <text> <dir> <command ...>
  rf_row() {
    _t=$1; _d=$2; shift 2
    if "$@" "$_d"; then ok "$RF_ROWS: $_t"
    else ko "$RF_ROWS: $_t (rc=$(rf_rc "$_d" 2>/dev/null), release $(rf_rel "$_d"), tag $(rf_tag "$_d"), update.json $(cat "$RF/$_d/feed" 2>/dev/null)): $(sed -n '/^PATCH\|^DELETE\|[a-z][0-9]* [0-9.]*$/p' "$RF/$_d/calls" | tail -n 6 | tr '\n' ';') $(tail -n 2 "$RF/$_d/log.9" | tr '\n' ' ')"; fi
  }
  if ! (rf_fixture) > "$RF/fixture.log" 2>&1; then
    ko "$RF_ROWS: the fixture repository could not be made: $(tail -n 2 "$RF/fixture.log" | tr '\n' ' ')"
  else
    # every run has a forge of its own; they run beside each other, four at a time
    rf_i=0
    while IFS='|' read -r rf_n rf_a rf_b rf_c; do
      set --; for _f in "$rf_a" "$rf_b" "$rf_c"; do [ -z "$_f" ] || set -- "$@" "$_f"; done
      rf_job "$rf_n" 9 "$@" < /dev/null > /dev/null 2>&1 &
      rf_i=$((rf_i + 1)); [ $((rf_i % 4)) != 0 ] || wait
    done <<'EOF'
good
list-refused-once|GET ^/releases$ any 1 text500
address-refused-once|GET /assets/[0-9]+$ any 1 html502
tag-refused-once|GET ^/tags/ pub 1 text500
tag-no-reply-once|GET ^/tags/ pub 1 noreply
tag-half-once|GET ^/tags/ pub 1 half
forge-restarts|PATCH ^/releases/ any 1 ok done,away:2
state-refused-once|POST /assets any 1 text500|GET ^/releases/[0-9]+$ any 1 text500
publish-refused|PATCH ^/releases/ any 1 text500 tag
publish-given-up|PATCH ^/releases/ any 1 html504 tag
publish-late|PATCH ^/releases/ any 1 html504 late:2
publish-late-lost|PATCH ^/releases/ any 1 noreply late:10
publish-late-after-read|PATCH ^/releases/ any 1 html504 late:read
tag-unreadable|PATCH ^/releases/ any 1 text500 tag,gitaway|GET ^/tags/ pub -1 text500
refused-three-times|GET ^/releases$ any 3 empty503|GET ^/tags/ pub 3 empty503|GET ^/owner/repo/(raw|releases/download)/ pub 1 html502
list-never|GET ^/releases$ any -1 text500
list-silent|GET ^/releases$ any -1 hang
name-check-lost|GET ^/tags/ any -1 noreply
tag-never|GET ^/tags/ pub -1 text500
forge-gone|PATCH ^/releases/ any 1 ok done,away:1000000
tag-elsewhere|PATCH ^/releases/ any 1 ok foreign,done
tag-elsewhere-refused|PATCH ^/releases/ any 1 text500 foreign
publish-refused-early|PATCH ^/releases/ any 1 text500
upload-refused|POST /assets any 1 text500
delete-refused|POST /assets any 1 text500|DELETE . any -1 text500
state-never|PATCH ^/releases/ any 1 text500 tag|GET ^/releases pub -1 text500
state-page|PATCH ^/releases/ any 1 text500 tag|GET ^/releases pub -1 html200
publish-much-later|PATCH ^/releases/ any 1 html504 late:1800
publish-much-later-lost|PATCH ^/releases/ any 1 noreply late:1800
publish-late-502|PATCH ^/releases/ any 1 html502 late:2
publish-late-503|PATCH ^/releases/ any 1 empty503 late:2
publish-slow|PATCH ^/releases/ any 1 hang late:5
publish-reply-lost|PATCH ^/releases/ any 1 noreply done
publish-command-ended|PATCH ^/releases/ any 1 killed done
all-silent|PATCH ^/releases/ any 1 hang tag|GET . pub -1 hang|DELETE . any -1 hang
EOF
    wait
    # the release after one whose publish was refused, on a copy of that forge
    cp -R "$RF/publish-refused" "$RF/next-release"
    rf_job next-release 10 > /dev/null 2>&1
    env RF_DIR="$RF/next-release" RF_EXPECT=x RF_GIT="$_rf_git" python3 -I -S "$RF/forge.py" body v1.0-ci10 > "$RF/body-next" 2>&1

    # the job of the workflow has 170 minutes: a job that ends itself does so before that, and in few requests
    rf_bounded() { [ "$(cat "$RF/$1/clock")" -lt 10200 ] && [ "$(wc -l < "$RF/$1/calls")" -lt 100 ]; }
    rf_no_draft_asked() { rf_stopped "$1" && [ "$(rf_count "$1" '^POST ')" = 0 ] && [ "$(rf_rel "$1")" = none ] && rf_bounded "$1"; }
    rf_no_draft_asked_500() { rf_no_draft_asked "$1" && grep -q 'returned error: 500' "$RF/$1/log.9"; }
    rf_draft_gone() { rf_stopped "$1" && [ "$(rf_rel "$1")" = none ] && [ "$(rf_tag "$1")" = none ]; }
    rf_live_failed() { rf_live "$1" && [ "$(rf_rc "$1")" != 0 ] && [ "$(rf_rc "$1")" != 124 ] && [ "$(cat "$RF/$1/feed")" = v1.0-ci8 ] && rf_bounded "$1"; }
    rf_live_failed_both() { rf_live_failed "$1" && rf_live_failed "$2"; }
    rf_live_failed_500() { rf_live_failed "$1" && grep -q 'returned error: 500' "$RF/$1/log.9"; }
    rf_all_kept_named() { rf_stopped "$1" && [ "$(rf_rel "$1")" = draft ] && [ "$(rf_tag "$1")" = "$(cat "$RF/sha")" ] && ! grep -q '^DELETE ' "$RF/$1/calls" && rf_named "$1"; }
    rf_both_or_told() { rf_draft_gone "$1" || rf_all_kept_named "$1"; }
    rf_next_lists() { [ "$(rf_rel "$1" v1.0-ci10)" = public ] && grep -q -x 'Changes since v1.0-ci8:' "$RF/body-next" && grep -q -x -e '- fix the thing' "$RF/body-next"; }
    # a tag that stays without its release is named; a draft that stays by its number or its tag
    rf_leftover_named() { [ "$(rf_tag "$1")" = none ] || { if [ "$(rf_rel "$1")" = none ]; then rf_after "$1" | grep -v '^curl: ' | grep -q -w 'v1\.0-ci9'; else rf_named "$1"; fi; }; }
    rf_tag_untouched() { rf_stopped "$1" && [ "$(rf_tag "$1")" = "$(cat "$RF/sha")" ] && [ "$(rf_count "$1" '^DELETE /tags/')" = 0 ]; }
    rf_elsewhere() {
      [ "$(rf_rc "$1")" = 1 ] && grep -q -x "ERROR: published tag v1.0-ci9 points at $(cat "$RF/sha-before"), expected $(cat "$RF/sha")" "$RF/$1/log.9" \
        && [ "$(rf_rel "$1")" = public ] && [ "$(rf_tag "$1")" = "$(cat "$RF/sha-before")" ] && ! grep -q '^DELETE ' "$RF/$1/calls" \
        && [ "$(sed '1,/^PATCH /d' "$RF/$1/calls" | wc -l)" -eq 1 ] && [ "$(cat "$RF/$1/clock")" = 0 ]
    }
    rf_elsewhere_refused() { rf_stopped "$1" && [ "$(rf_tag "$1")" = "$(cat "$RF/sha-before")" ] && [ "$(rf_count "$1" '^DELETE /tags/')" = 0 ]; }
    rf_ended_with() { [ "$(rf_rc "$2")" = "$1" ]; }
    rf_one_delete() { rf_stopped "$1" && [ "$(rf_count "$1" '^DELETE /releases/101 ')" = 1 ] && rf_bounded "$1"; }
    rf_silent() { [ "$(rf_rc "$1")" = 28 ] && ! grep -q '^DELETE ' "$RF/$1/calls" && rf_named "$1" && rf_bounded "$1"; }

    rf_row "a forge that answers well: released, update.json names it" good rf_whole
    if rf_whole good; then
      # a read refused once and then answered
      rf_row "the release list is refused once with a text, then answered: released" list-refused-once rf_whole
      rf_row "the address of an uploaded file is refused once with a page of the proxy, then answered: released" address-refused-once rf_whole
      rf_row "the tag check after the publish is refused once with a text: update.json names the release" tag-refused-once rf_whole
      rf_row "the state of the draft is refused once with a text in the clean-up: the draft is deleted" state-refused-once rf_draft_gone
      rf_row "reads refused three times without a text, a download and the feed once: released" refused-three-times rf_whole
      # the tag check after the publish gets no answer
      rf_row "the tag check after the publish gets an empty reply once: update.json names the release" tag-no-reply-once rf_whole
      rf_row "the tag check after the publish gets half an answer once: update.json names the release" tag-half-once rf_whole
      rf_row "the forge is away for two seconds after the publish: update.json names the release" forge-restarts rf_whole
      rf_row "the tag check is refused every time: the job fails with the forge's error, release and tag stay" tag-never rf_live_failed_500
      rf_row "the forge is gone after the publish: the job fails in bounded time, release and tag stay" forge-gone rf_live_failed
      rf_row "the published tag points at another commit: stops at once with its message, nothing deleted" tag-elsewhere rf_elsewhere
      # reads that never get an answer, before anything is published
      rf_row "the release list is refused every time: the job fails with the forge's error, no draft" list-never rf_no_draft_asked_500
      rf_row "the release list never answers: the job fails in bounded time, no draft" list-silent rf_no_draft_asked
      rf_row "the check for a tag of the name gets no reply: the job fails, no draft" name-check-lost rf_no_draft_asked
      # the publish request fails
      rf_row "publish refused after the forge made the tag: draft and tag are gone" publish-refused rf_draft_gone
      rf_row "the release after a refused publish lists its changes since the last real release" next-release rf_next_lists
      rf_row "publish without an answer from the forge, never finished: draft and tag both gone, or both kept and named in the log" publish-given-up rf_both_or_told
      rf_row "publish refused, the tag cannot be read: what stays at the forge is named in the log" tag-unreadable rf_leftover_named
      rf_row "publish refused, the tag cannot be read: the tag is not deleted" tag-unreadable rf_tag_untouched
      rf_row "publish refused before a tag was made: the draft is gone" publish-refused-early rf_draft_gone
      rf_row "publish refused: the job ends with the status of the failed request" publish-refused-early rf_ended_with 22
      rf_row "publish refused, the tag of that name points at another commit: the tag stays" tag-elsewhere-refused rf_elsewhere_refused
      rf_row "publish refused, the state of the release is refused every time: nothing deleted, named in the log" state-never rf_all_kept_named
      rf_row "publish refused, the state of the release is a page of the proxy: nothing deleted, named in the log" state-page rf_all_kept_named
      # the forge finishes the publish although the request failed
      rf_row "the forge finishes the publish two seconds after a 504 of the proxy: release and tag stay" publish-late rf_live
      rf_row "the forge finishes the publish ten seconds after the connection was lost: release and tag stay" publish-late-lost rf_live
      rf_row "the forge finishes the publish right after the clean-up read a draft: release and tag stay" publish-late-after-read rf_live
      rf_row "the forge finishes the publish half an hour after a 504 or a lost connection: release and tag stay, the job fails" publish-much-later rf_live_failed_both publish-much-later-lost
      rf_row "the forge finishes the publish two seconds after a 502 or 503: release and tag stay, the job fails" publish-late-502 rf_live_failed_both publish-late-503
      rf_row "the forge finishes the publish while the request still waits: release and tag stay, the job fails" publish-slow rf_live_failed
      rf_row "the publish request times out: the job ends with the status of the failed request" publish-slow rf_ended_with 28
      rf_row "published, the answer is lost: release and tag stay, the job fails" publish-reply-lost rf_live_failed
      rf_row "published, curl is ended before it has the answer: release and tag stay, the job fails" publish-command-ended rf_live_failed
      rf_row "the forge falls silent at the publish: nothing deleted, named in the log, ended in bounded time" all-silent rf_silent
      # a failure before the publish request
      rf_row "an upload is refused: the draft is gone, no tag" upload-refused rf_draft_gone
      rf_row "an upload and the deletion of the draft are refused: one deletion request, the job ends" delete-refused rf_one_delete
    fi
    # in all of these runs together
    _rf_bad=""; _rf_leak=""; _rf_old=""
    for _d in "$RF"/*/rc.9; do
      _d=${_d%/rc.9}; _w=${_d##*/}
      for _c in "$_d"/calls.*; do
        [ -z "$(grep -e '^POST ' -e '^PATCH ' -e '^DELETE ' "$_c" | cut -d' ' -f1,2 | sort | uniq -d)" ] || _rf_bad="$_rf_bad $_w"
      done
      ! grep -q -r -F -e "$_rf_tok" "$_d/argv" "$_d"/log.* "$_d/job" || _rf_leak="$_rf_leak $_w"
      grep -q -x "v1.0-ci8 $(cat "$RF/sha-before")" "$_d/tags" && grep -q '^v1\.0-ci7 ' "$_d/tags" && grep -q -x 'v1.0-ci8 public' "$_d/releases" || _rf_old="$_rf_old $_w"
    done
    if [ -z "$_rf_bad" ]; then ok "$RF_ROWS: in no run a POST, PATCH or DELETE is sent twice"; else ko "$RF_ROWS: a POST, PATCH or DELETE is sent twice:$_rf_bad"; fi
    if [ -z "$_rf_leak" ]; then ok "$RF_ROWS: in no run the token is in an argument, the log or a file left behind"; else ko "$RF_ROWS: the token is in an argument, the log or a file left behind:$_rf_leak"; fi
    if [ -z "$_rf_old" ]; then ok "$RF_ROWS: in every run the last release and the tags of earlier runs stay, one without a release too"; else ko "$RF_ROWS: the last release or a tag of an earlier run is gone:$_rf_old"; fi
  fi
else
  skip "$RF_ROWS (host-only: needs bash, python3, git, unzip, base64, timeout and an openssl with Ed25519)"
fi

# -- release of an older commit, drafts left behind (module-ci.sh release). Forgejo's "Re-run" of a run keeps its
# commit and its run number, so a run that failed can come back after a newer commit was released: it stops before
# anything is published. A cancelled job is killed, its draft stays at the forge: the next run names it in its log and
# leaves it there. Real: the whole release mode, with the forge, the commands and the fixture of the block above.
RO_ROWS="release of an older commit"; RD_ROWS="release with a draft left behind"
if [ -s "${RF:-}/sha-before" ]; then
  RO_X=$(cat "$RF/sha"); RO_LAST=$(cat "$RF/sha-before")
  ro_git() { git -C "$RF/seed" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }
  # ro_commit <name> <parent> <seconds after the commit of the fixture>: one more commit, its sha in RF/commit-<name>
  ro_commit() {
    _at="$(($(ro_git log -1 --format=%ct "$RO_X") + $3)) +0000"
    ro_git checkout -q --detach "$2" && echo "$1" > "$RF/seed/$1" && ro_git add -A \
      && GIT_AUTHOR_DATE="$_at" GIT_COMMITTER_DATE="$_at" ro_git commit -q -m "work $1" && ro_git rev-parse HEAD > "$RF/commit-$1"
  }
  ro_sha() { cat "$RF/commit-$1"; }
  # ro_new <dir> [<commit of main>]: a forge as the fixture has it, its last release written as the job writes it
  ro_new() {
    cp -R "$RF/base" "$RF/$1" && ro_git push -q "$RF/$1/forge/owner/repo.git" "${2:-$RO_X}:refs/heads/main" \
      && ro_put "$1" 8 v1.0-ci8 "$RO_LAST" false "$(printf 'Built by module-release #8 from %.12s (fixture).\nversionCode 20\nsha256 x  Mod-v1.0-ci8.zip\nupdateJson x' "$RO_LAST")"
  }
  # ro_put <dir> <number> <tag> <target> <draft: true|false> <text>: a release put into the forge
  ro_put() {
    python3 -I -S -c 'import json, sys
p, i, tag, target, draft, body = sys.argv[1:]
s = json.load(open(p))
s["rel"][i] = {"id": int(i), "tag_name": tag, "name": tag if body else "", "body": body, "draft": draft == "true", "gone": False, "assets": {}, "target": target}
json.dump(s, open(p, "w"))' "$RF/$1/state.json" "$2" "$3" "$4" "$5" "$6"
  }
  ro_tag() { ro_git push -q "$RF/$1/forge/owner/repo.git" "$3:refs/tags/$2"; }
  # ro_run <dir> <run number> <commit> [<fault> ...]: one run; what was at the forge before it is in <dir>/before
  ro_run() {
    _o=$1 _m=$2; RF_COMMIT=$3; shift 3; : > "$RF/$_o/argv"; ro_there "$_o" > "$RF/$_o/before"
    rf_job "$_o" "$_m" "$@" < /dev/null
  }
  ro_there() {
    git -C "$RF/$1/forge/owner/repo.git" for-each-ref --format='%(refname) %(objectname)'
    python3 -I -S -c 'import json, sys
for r in json.load(open(sys.argv[1]))["rel"].values():
    if not r["gone"]: print(r["id"], r["tag_name"], r["draft"])' "$RF/$1/state.json"
  }
  ro_copy() { cp -R "$RF/$1" "$RF/$2"; }
  # the scenarios; each has a forge of its own
  ro_after() {
    ro_new after "$(ro_sha newer)" && ro_run after 9 "$RO_X" 'POST /assets any 1 text500' && ro_run after 10 "$(ro_sha newer)" || return 1
    for _s in old-again next-run same-commit; do ro_copy after $_s || return 1; done
    ro_run old-again 9 "$RO_X"
    ro_run next-run 11 "$(git -C "$RF/next-run/forge/owner/repo.git" rev-parse main)"
    ro_run same-commit 11 "$(ro_sha newer)"
  }
  ro_same_moment() { ro_new same-moment "$(ro_sha moment)" && ro_run same-moment 10 "$(ro_sha moment)" && ro_run same-moment 9 "$RO_X"; }
  ro_feed_behind() {
    ro_new feed-behind "$(ro_sha newer)" && ro_run feed-behind 10 "$(ro_sha newer)" 'GET ^/tags/ pub -1 text500' && ro_copy feed-behind feed-again || return 1
    ro_run feed-behind 9 "$RO_X"
    ro_run feed-again 11 "$(ro_sha newer)"
  }
  ro_earlier() { ro_new earlier && ro_run earlier 12 "$(ro_git rev-parse v1.0-ci7)"; }
  ro_again() { ro_new again "$(ro_sha newer)" && ro_run again 9 "$RO_X" 'POST /assets any 1 text500' && cp "$RF/again/rc.9" "$RF/again/rc-first" && ro_run again 9 "$RO_X"; }
  # a repository that never had a release, a tag or an update.json
  ro_first() {
    cp -R "$RF/base" "$RF/first" && rm -rf "$RF/first/forge/owner/repo.git" && git init -q --bare "$RF/first/forge/owner/repo.git" \
      && git -C "$RF/first/forge/owner/repo.git" symbolic-ref HEAD refs/heads/main \
      && ro_git push -q "$RF/first/forge/owner/repo.git" "$(ro_sha first):refs/heads/main" \
      && printf '%s\n' '{"clock": 0, "last": 100, "asked": false, "away": 0, "pending": null, "faults": [], "rel": {}}' > "$RF/first/state.json" \
      && ro_run first 1 "$(ro_sha first)"
  }
  # the original project's tag v1.1 has a release here, made by hand: free text, a branch as its target
  ro_original() {
    ro_new "$1" "$2" && ro_tag "$1" v1.1 "$(ro_sha original)" && ro_put "$1" 9 v1.1 main false "$(printf 'The original project, 1.1\n\n* news')" && ro_run "$1" 9 "$3"
  }
  ro_tag_ahead() { ro_new tag-ahead "$(ro_sha newer)" && ro_tag tag-ahead v1.1 "$(ro_sha newer)" && ro_run tag-ahead 9 "$RO_X"; }
  ro_draft_ahead() { ro_new draft-ahead "$(ro_sha newer)" && ro_run draft-ahead 10 "$(ro_sha newer)" 'POST /assets any 1 jobended' && ro_run draft-ahead 9 "$RO_X"; }
  ro_left() {
    ro_new left && ro_run left 9 "$RO_X" 'POST /assets any 1 jobended' || return 1
    for _s in left-next left-two left-same; do ro_copy left $_s || return 1; done
    ro_run left-next 10 "$RO_X"
    ro_run left-same 9 "$RO_X"
    ro_run left-two 10 "$RO_X" 'POST /assets any 1 jobended' && ro_run left-two 11 "$RO_X"
  }
  ro_by_hand() {
    ro_new by-hand && ro_put by-hand 9 v2.0 main true "" && ro_put by-hand 10 v3.0 main true "$(printf 'versionCode 900\nnot ready')" && ro_run by-hand 9 "$RO_X"
  }
  # work on a side branch from before a release, merged into main after it: a run on that work, then one on the merge
  ro_side() {
    ro_new side-branch "$(ro_sha newer)" && ro_run side-branch 10 "$(ro_sha newer)" \
      && ro_git fetch -q "$RF/side-branch/forge/owner/repo.git" main && ro_git checkout -q --detach FETCH_HEAD \
      && ro_git merge -q --no-ff -m "merge the side branch" "$(ro_sha side)" && ro_git rev-parse HEAD > "$RF/commit-side-merged" \
      && ro_git push -q "$RF/side-branch/forge/owner/repo.git" HEAD:refs/heads/main || return 1
    ro_copy side-branch side-merged && ro_run side-branch 9 "$(ro_sha side)" && ro_run side-merged 11 "$(ro_sha side-merged)"
  }
  # the built module of the next run has the next version
  ro_next_version() {
    ro_new next-version && ro_run next-version 9 "$RO_X" 'POST /assets any 1 jobended' \
      && python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z: z.writestr("module.prop", "id=mod\nversion=v1.1\nversionCode=22\nupdateJson=x\n")' "$RF/next-version/job/src/.ci-out/module.zip" \
      && ro_run next-version 10 "$RO_X"
  }
  ro_page() { ro_new list-page && ro_run list-page 9 "$RO_X" 'GET ^/releases$ any -1 html200'; }

  # what a run left: exit status, releases, tags, main
  ro_main() { git -C "$RF/$1/forge/owner/repo.git" rev-parse main; }
  ro_vc() { git -C "$RF/$1/forge/owner/repo.git" show main:.forgejo/update.json | python3 -I -S -c 'import json,sys; print(json.load(sys.stdin)["versionCode"])'; }
  ro_writes() { sed -n -e 's/^\(POST\|PATCH\|DELETE\|PUT\) \([^ ?]*\).*/\1 \2/p' "$RF/$1/calls"; grep -e '^git push ' -e '^git .* push ' "$RF/$1/argv"; }
  # ro_released <dir> <run number> <commit>: exit 0, public, the tag at that commit, main's update.json names it
  ro_released() {
    [ "$(rf_rc "$1" "$2")" = 0 ] && [ "$(rf_rel "$1" "v1.0-ci$2")" = public ] && [ "$(rf_tag "$1" "v1.0-ci$2")" = "$3" ] && [ "$(cat "$RF/$1/feed")" = "v1.0-ci$2" ]
  }
  # the job failed by itself, sent the forge nothing to write, and all there is as it was
  ro_refused() {
    [ "$(rf_rc "$1" "$2")" != 0 ] && [ "$(rf_rc "$1" "$2")" -lt 124 ] && [ -z "$(ro_writes "$1")" ] && ro_there "$1" | cmp -s - "$RF/$1/before"
  }
  # the log names the draft v1.0-ci<n> by its tag or its number
  ro_names() { grep -v '^curl: ' "$RF/$1/log.$2" | grep -q -w -e "v1\.0-ci$3" -e "$4"; }
  # ro_row <text> <dir> <run number> <command ...>
  ro_row() {
    _t=$1 _d=$2 _n=$3; shift 3
    if "$@"; then ok "$_t"
    else ko "$_t (rc=$(rf_rc "$_d" "$_n" 2>/dev/null), releases: $(tr '\n' ',' < "$RF/$_d/releases" 2>/dev/null) update.json $(cat "$RF/$_d/feed" 2>/dev/null)): $(ro_writes "$_d" | tr '\n' ';') $(tail -n 2 "$RF/$_d/log.$_n" 2>/dev/null | tr '\n' ' ')"; fi
  }
  if ! { ro_commit newer "$RO_X" 60 && ro_commit side "$RO_X" 30 && ro_commit moment "$RO_X" 0 && ro_commit original "$(ro_git rev-parse v1.0-ci7)" 120 \
      && ro_git checkout -q --detach "$RO_X" && ro_git merge -q --no-ff -m "merge the original project" "$(ro_sha original)" \
      && ro_git rev-parse HEAD > "$RF/commit-merged" && ro_commit later "$(ro_sha merged)" 180 \
      && ro_git checkout -q --orphan empty "$RO_X" && ro_git rm -q --cached .forgejo/update.json && rm "$RF/seed/.forgejo/update.json" \
      && ro_git commit -q -m "first work" && ro_git rev-parse HEAD > "$RF/commit-first"; } > "$RF/ro.log" 2>&1; then
    ko "$RO_ROWS: the fixture commits could not be made: $(tail -n 2 "$RF/ro.log" | tr '\n' ' ')"
  else
    ro_i=0
    for _f in ro_after ro_left ro_feed_behind ro_same_moment ro_again ro_draft_ahead ro_earlier ro_first ro_tag_ahead ro_by_hand ro_page ro_side ro_next_version \
      "ro_original original-aside $RO_X $RO_X" "ro_original original-merged $(ro_sha later) $(ro_sha merged)"; do
      # shellcheck disable=SC2086
      $_f > "$RF/scenario.$ro_i" 2>&1 &
      ro_i=$((ro_i + 1)); [ $((ro_i % 4)) != 0 ] || wait
    done
    wait

    ro_old_again() { [ "$(rf_rc after 9)" != 0 ] && ro_released after 10 "$(ro_sha newer)" && ro_refused old-again 9; }
    ro_same_moment_ok() { [ "$(rf_rel same-moment v1.0-ci10)" = public ] && ro_refused same-moment 9; }
    ro_side_stops() { [ "$(rf_rc side-branch 10)" = 0 ] && ro_refused side-branch 9; }
    ro_behind() { [ "$(rf_rel feed-behind v1.0-ci10)" = public ] && [ "$(cat "$RF/feed-again/rc.10")" != 0 ] && ro_refused feed-behind 9; }
    # a line of the job itself that is none of those it writes today on its way to the draft or for another stop
    ro_says_why() {
      ro_refused "$1" "$2" && grep -e '^ERROR: .' -e '^==> .' "$RF/$1/log.$2" \
        | grep -q -v -e '^==> version' -e '^==> zip ' -e '^==> signed ' -e 'exists (or the check failed)' -e 'cannot read the release list' -e '^ERROR: base .* not in main$'
    }
    ro_next() { ro_released next-run 11 "$(sed -n 's/^refs\/heads\/main //p' "$RF/next-run/before")" && [ "$(ro_vc next-run)" -gt "$(ro_vc after)" ]; }
    ro_same_commit() { ro_released same-commit 11 "$(ro_sha newer)" && [ "$(ro_vc same-commit)" -gt "$(ro_vc after)" ]; }
    # the release before it has versionCode 21, update.json still the 20 of the one before that
    ro_feed_again() { ro_released feed-again 11 "$(ro_sha newer)" && [ "$(ro_vc feed-again)" = 22 ]; }
    ro_again_ok() { [ "$(cat "$RF/again/rc-first")" != 0 ] && ro_released again 9 "$RO_X"; }
    ro_five_writes() {
      _id=$(sed -n 's/^PATCH \/releases\/\([0-9]*\) .*/\1/p' "$RF/$1/calls")
      [ "$(ro_writes "$1")" = "$(printf '%s\n' "POST /releases" "POST /releases/$_id/assets" "POST /releases/$_id/assets" "PATCH /releases/$_id" "POST /push_mirrors-sync" "git push -q origin HEAD:refs/heads/main")" ]
    }
    ro_five_writes_both() { ro_five_writes next-run && ro_five_writes left-next; }
    ro_ahead_ok() { [ "$(rf_rc draft-ahead 10)" = 137 ] && ro_released draft-ahead 9 "$RO_X" && [ "$(rf_rel draft-ahead v1.0-ci10)" = draft ]; }
    ro_page_ok() { ro_refused list-page 9; }

    ro_row "$RO_ROWS: a run that failed is started again after a newer commit was released: stops, nothing at the forge changes" old-again 9 ro_old_again
    ro_row "$RO_ROWS: the log of that run says why it stopped" old-again 9 ro_says_why old-again 9
    ro_row "$RO_ROWS: both commits were made in the same second: stops too" same-moment 9 ro_same_moment_ok
    ro_row "$RO_ROWS: the newer release is public, its update.json never reached main: stops too" feed-behind 9 ro_behind
    ro_row "$RO_ROWS: a new run on a commit from before the last release: stops too" earlier 12 ro_refused earlier 12
    ro_row "$RO_ROWS: work of a side branch that was merged after the last release: stops too" side-branch 9 ro_side_stops
    ro_row "$RO_ROWS: the merge of that side branch, which has the released work too: released" side-merged 11 ro_released side-merged 11 "$(ro_sha side-merged)"
    ro_row "$RO_ROWS: the next run on top of the update.json commit of a release: released" next-run 11 ro_next
    ro_row "$RO_ROWS: one more run on the very commit of the last release: released" same-commit 11 ro_same_commit
    ro_row "$RO_ROWS: one more run on the commit of a release whose update.json never reached main: released, above its versionCode" feed-again 11 ro_feed_again
    ro_row "$RO_ROWS: a run that failed is started again, main has moved, nothing was released since: released" again 9 ro_again_ok
    ro_row "$RO_ROWS: the first release of a repository without release, tag and update.json: released" first 1 ro_released first 1 "$(ro_sha first)"
    ro_row "$RO_ROWS: the newest release is one of the original project at a later commit outside main: released" original-aside 9 ro_released original-aside 9 "$RO_X"
    ro_row "$RO_ROWS: the newest release is one of the original project, merged into the run's commit: released" original-merged 9 ro_released original-merged 9 "$(ro_sha merged)"
    ro_row "$RO_ROWS: a newer commit has a tag but no release: released" tag-ahead 9 ro_released tag-ahead 9 "$RO_X"
    ro_row "$RO_ROWS: a newer commit has a draft only: released, the draft stays" draft-ahead 9 ro_ahead_ok
    ro_row "$RO_ROWS: the release list is a page of the proxy: stops, nothing at the forge changes" list-page 9 ro_page_ok
    ro_row "$RO_ROWS: a good run sends the forge its five write requests and one push, with a draft left behind too" next-run 11 ro_five_writes_both

    # the draft of the run that was ended is 101, that of the next one 102
    ro_left_ok() { [ "$(rf_rc left 9)" = 137 ] && [ "$(rf_rel left)" = draft ]; }
    ro_named_next() { ro_left_ok && [ "$(rf_rc left-next 10)" = 0 ] && ro_names left-next 10 9 101; }
    ro_named_version() {
      [ "$(rf_rc next-version 9)" = 137 ] && [ "$(rf_rc next-version 10)" = 0 ] && [ "$(rf_rel next-version v1.1-ci10)" = public ] \
        && [ "$(rf_rel next-version)" = draft ] && ro_names next-version 10 9 101
    }
    ro_named_two() { ro_left_ok && [ "$(rf_rc left-two 10)" = 137 ] && [ "$(rf_rc left-two 11)" = 0 ] && ro_names left-two 11 9 101 && ro_names left-two 11 10 102; }
    ro_named_ahead() { ro_ahead_ok && ro_names draft-ahead 9 10 101; }
    ro_kept() { ro_left_ok && ro_released left-next 10 "$RO_X" && ro_released left-two 11 "$RO_X" && [ "$(rf_rel left-next)" = draft ] && [ "$(rf_rel left-two)" = draft ] && [ "$(rf_rel left-two v1.0-ci10)" = draft ]; }
    ro_same_run() { ro_left_ok && ro_refused left-same 9 && ro_names left-same 9 9 101; }
    ro_hand_kept() { ro_released by-hand 9 "$RO_X" && [ "$(rf_rel by-hand v2.0)" = draft ] && [ "$(rf_rel by-hand v3.0)" = draft ] && [ "$(ro_vc by-hand)" = 21 ]; }

    ro_row "$RD_ROWS: the job was killed during the upload: the next run names the draft in its log" left-next 10 ro_named_next
    ro_row "$RD_ROWS: the next run has the next version: names the draft too" next-version 10 ro_named_version
    ro_row "$RD_ROWS: two jobs were killed: the next run names both drafts" left-two 11 ro_named_two
    ro_row "$RD_ROWS: the draft is of a newer commit than the next run: named in its log" draft-ahead 9 ro_named_ahead
    ro_row "$RD_ROWS: the next run is released, the drafts stay" left-next 10 ro_kept
    ro_row "$RD_ROWS: the killed run itself is started again: stops, names the draft and leaves it" left-same 9 ro_same_run
    ro_row "$RD_ROWS: drafts made by hand, one without a text, one with a versionCode: released, they stay and do not count" by-hand 9 ro_hand_kept
  fi
else
  skip "$RO_ROWS, $RD_ROWS (host-only: needs the forge of the rows above)"
fi

# -- release content (module-ci.sh build, then release): what is signed and published is the dispatched commit,
# whatever the build user left in the work tree or the output folder; a project that lists no paths publishes the
# zip its build left. And versionCode limit (release): root managers hold the number in 32 bits, 999999999 is the
# last one released. Real: both modes as the workflow runs them, this repository's conf (without the upstream
# check). Stand-ins: setpriv and chown of the build step above, the forge, commands and fixture of the release
# blocks above. Each run has a forge of its own.
PK_ROWS="release content"; NR_ROWS="release versionCode limit"
if [ -s "${RF:-}/sha-before" ] && [ -x "${BW:-}/bin/setpriv" ] && command -v zip > /dev/null 2>&1; then
  # the paths a phone gets; the picture has a name of its own here, in the conf too: the list is the conf's
  PK_SHIP="META-INF sh webroot action.sh customize.sh module.prop post-fs-data.sh service.sh uninstall.sh picture.png"
  # pk_commits: the commits of the scenarios on top of the fixture's. tests/run.sh does what the scenario has in job/suite-does
  pk_commits() {
    umask 022
    ro_git checkout -q -f --detach "$RO_X" && cd "$RF/seed" && mkdir -p META-INF/com sh/empty webroot tests || return 1
    for _f in META-INF/com/update-binary sh/common.sh webroot/index.html action.sh customize.sh post-fs-data.sh service.sh uninstall.sh picture.png README.md; do
      echo "text of $_f" > "$_f" || return 1
    done
    echo "text of sh/tool" > sh/tool && chmod 755 sh/tool && : > sh/empty/.gitkeep || return 1
    printf 'id=mod\nversion=v1.0\nversionCode=21\nauthor=a\nupdateJson=x\n' > module.prop
    printf 'echo ran >> ../suite-ran\n[ ! -f ../suite-does ] || . ../suite-does\n' > tests/run.sh
    sed -e 's/^UPSTREAM_URL=.*/UPSTREAM_URL=/' -e 's/trust-user-certs\.png/picture.png/g' "$TUC_REPO/.forgejo/module-ci.conf" > .forgejo/module-ci.conf
    cp "$TUC_REPO/.forgejo/module-ci.sh" .forgejo/ && ro_commit pk-listed HEAD 60 || return 1
    echo "later work" >> service.sh; echo "later work" > sh/later.sh
    printf '{"version": "v1.0-ci8", "versionCode": 500}\n' > .forgejo/update.json
    ro_commit pk-later HEAD 120 && ro_git checkout -q --detach "$RO_X" || return 1
    printf 'ZIP_PREFIX=Mod\nprebuilt() {\n  mkdir up && printf "id=up\\nversion=v7\\nversionCode=70\\n" > up/module.prop && echo theirs > up/theirs || return 1\n  (cd up && zip -qr "$OUT/module.zip" .) && echo "example/up v7" > "$OUT/upstream-desc"\n}\n' > .forgejo/module-ci.conf
    cp "$TUC_REPO/.forgejo/module-ci.sh" .forgejo/ && ro_commit pk-prebuilt HEAD 60 && ro_git checkout -q --detach "$RO_X" || return 1
    printf 'ZIP_PREFIX=Mod\nbuild() { echo compiled > made; pack_paths module.prop made; }\n' > .forgejo/module-ci.conf
    cp "$TUC_REPO/.forgejo/module-ci.sh" .forgejo/ && ro_commit pk-own HEAD 60 && ro_git checkout -q --detach "$RO_X" || return 1
    printf 'ZIP_PREFIX=Mod\nVERSION_CODE_OFFSET=3\n' > .forgejo/module-ci.conf
    ro_commit nr-offset HEAD 60 || return 1
    for _f in 999999998 999999999 18446744073709551637; do
      ro_git checkout -q --detach "$RO_X" && printf '{"version": "v1.0-ci8", "versionCode": %s}\n' "$_f" > .forgejo/update.json \
        && ro_commit "nr-feed-$_f" HEAD 60 || return 1
    done
  }
  # pk_run <dir> <commit>: the Build step, as the workflow calls it, then job/between, then the Release step
  pk_run() {
    umask 022
    mv "$RF/$1/job/src" "$RF/$1/job/src-of-the-fixture" && git clone -q "$RF/seed" "$RF/$1/job/src" \
      && git -C "$RF/$1/job/src" checkout -q --detach "$2" || return 1
    _r=0
    (cd "$RF/$1/job" && env PATH="$BW/bin:$PATH" GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 TMPDIR="$RF/$1/job/tmp" \
      SERVER_URL=https://forge.invalid REPOSITORY=owner/repo BASE_SHA="$2" bash src/.forgejo/module-ci.sh build src) > "$RF/$1/build.log" 2>&1 || _r=$?
    echo "$_r" > "$RF/$1/build-rc"; [ "$_r" = 0 ] || return 1
    [ ! -f "$RF/$1/job/between" ] || (cd "$RF/$1/job" && . ./between) || return 1
    ro_run "$1" 9 "$2"
  }
  # a zip with another version and one file more
  cat > "$RF/other-zip.py" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("module.prop", "id=mod\nversion=v6.6\nversionCode=66\nauthor=a\nupdateJson=x\n"); z.writestr("sh/extra.sh", "extra\n")
PY
  pk_moved() { ro_new pk-moved "$(ro_sha pk-later)" && pk_run pk-moved "$(ro_sha pk-listed)"; }
  pk_tree() {
    ro_new pk-tree "$(ro_sha pk-listed)" || return 1
    # the last line: a reader of this clone's history gets the changed tree for the dispatched commit
    cat > "$RF/pk-tree/job/suite-does" <<'EOF'
echo more >> service.sh; : > uninstall.sh; echo extra > sh/extra.sh; rm sh/common.sh; chmod 755 customize.sh
git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m other && git replace "$BASE_SHA" HEAD
EOF
    pk_run pk-tree "$(ro_sha pk-listed)"
  }
  # root's tar takes the modes of an archive as they are, without the umask; with -p anybody's does
  pk_root() { export TAR_OPTIONS=-p; ro_new pk-root "$(ro_sha pk-listed)" && pk_run pk-root "$(ro_sha pk-listed)"; }
  pk_out() {
    ro_new pk-out "$(ro_sha pk-listed)" && printf 'python3 -I "%s" src/.ci-out/module.zip\n' "$RF/other-zip.py" > "$RF/pk-out/job/between" \
      && pk_run pk-out "$(ro_sha pk-listed)"
  }
  pk_prebuilt() { ro_new pk-prebuilt "$(ro_sha pk-prebuilt)" && pk_run pk-prebuilt "$(ro_sha pk-prebuilt)"; }
  pk_own() { ro_new pk-own "$(ro_sha pk-own)" && pk_run pk-own "$(ro_sha pk-own)"; }
  # nr_run <dir> <built number> <commit of the run> <commit of main> [<number of the last release>]
  nr_run() {
    ro_new "$1" "$4" && python3 -I -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z: z.writestr("module.prop", "id=mod\nversion=v1.0\nversionCode=%s\nupdateJson=x\n" % sys.argv[2])' "$RF/$1/job/src/.ci-out/module.zip" "$2" || return 1
    [ -z "${5:-}" ] || ro_put "$1" 8 v1.0-ci8 "$RO_LAST" false "$(printf 'Built by module-release #8 from x (fixture).\nversionCode %s\nsha256 x  Mod-v1.0-ci8.zip\nupdateJson x' "$5")" || return 1
    ro_run "$1" 9 "$3"
  }
  # the long number is no line of a release: one is in the changelog below its lines, one in a draft
  nr_text() {
    ro_new nr-text && ro_put nr-text 8 v1.0-ci8 "$RO_LAST" false "$(printf 'Built by module-release #8 from x (fixture).\nversionCode 20\nupdateJson x\n\n### Fixes\nversionCode 18446744073709551637')" \
      && ro_put nr-text 9 v2.0 main true "$(printf 'versionCode 18446744073709551637\nnot ready')" && ro_run nr-text 9 "$RO_X"
  }
  # pk_zip <dir>: where the zip of the release this run made public is
  pk_zip() {
    python3 -I -S -c 'import json, sys
for r in json.load(open(sys.argv[1] + "/state.json"))["rel"].values():
    if r["id"] > 100 and not r["gone"] and not r["draft"]:
        for n, i in r["assets"].items():
            if n.endswith(".zip"): print("%s/asset-%s" % (sys.argv[1], i))' "$RF/$1"
  }
  # pk_same <dir> <commit>: the published zip has the names, folders, modes and texts of that commit's listed
  # paths, without .gitkeep files; in module.prop the release step writes version, versionCode and updateJson
  pk_same() {
    _z=$(pk_zip "$1"); [ -n "$_z" ] || { echo "no public release" > "$RF/$1/differs"; return 1; }
    python3 -I -S - "$_z" "$RF/seed" "$2" "$PK_SHIP" > "$RF/$1/differs" 2>&1 <<'PY'
import subprocess, sys, zipfile
path, repo, sha, ship = sys.argv[1:]
def git(*a): return subprocess.run(["git", "-C", repo, *a], capture_output=True, check=True).stdout
def own(text): return [l.split("=")[0] if l.split("=")[0] in ("versionCode", "updateJson") else l for l in text.decode().splitlines()]
want = {}
for l in git("ls-tree", "-r", sha).decode().splitlines():
    meta, name = l.split("\t"); parts = name.split("/")
    if parts[0] not in ship.split(): continue
    for n in range(1, len(parts)): want["/".join(parts[:n]) + "/"] = (0o40755, b"")
    if parts[-1] != ".gitkeep": want[name] = (int(meta.split()[0], 8), git("show", sha + ":" + name))
z = zipfile.ZipFile(path)
have = {i.filename: (i.external_attr >> 16, z.read(i)) for i in z.infolist()}
want["module.prop"] = (want["module.prop"][0], own(want["module.prop"][1].replace(b"version=v1.0\n", b"version=v1.0-ci9\n")))
if "module.prop" in have: have["module.prop"] = (have["module.prop"][0], own(have["module.prop"][1]))
bad = [n for n in sorted(set(want) | set(have)) if want.get(n) != have.get(n)]
print(" ".join("%s(%s)" % (n, "missing" if n not in have else "added" if n not in want else "mode %o" % have[n][0] if want[n][0] != have[n][0] else "text") for n in bad))
sys.exit(1 if bad or len(have) != len(z.infolist()) else 0)
PY
  }
  pk_row() {
    _t=$1 _d=$2; shift 2
    if "$@"; then ok "$_t"
    else ko "$_t (build rc=$(cat "$RF/$_d/build-rc" 2>/dev/null), release rc=$(cat "$RF/$_d/rc.9" 2>/dev/null), releases: $(cat "$RF/$_d/releases" 2>/dev/null | tr '\n' ',')): $(cat "$RF/$_d/differs" 2>/dev/null) $(tail -n 1 "$RF/$_d/build.log" 2>/dev/null) $(tail -n 1 "$RF/$_d/log.9" 2>/dev/null)"; fi
  }
  if ! (pk_commits) > "$RF/pk.log" 2>&1; then
    ko "$PK_ROWS, $NR_ROWS: the fixture commits could not be made: $(tail -n 2 "$RF/pk.log" | tr '\n' ' ')"
  else
    pk_i=0
    for _f in pk_moved pk_tree pk_root pk_out pk_prebuilt pk_own nr_text \
      "nr_run nr-offset-last 999999996 $(ro_sha nr-offset) $(ro_sha nr-offset)" "nr_run nr-offset-over 999999997 $(ro_sha nr-offset) $(ro_sha nr-offset)" \
      "nr_run nr-wraps 18446744073709551637 $RO_X $RO_X" "nr_run nr-zeros 0000000021 $RO_X $RO_X" \
      "nr_run nr-feed-last 21 $RO_X $(ro_sha nr-feed-999999998)" "nr_run nr-feed-over 21 $RO_X $(ro_sha nr-feed-999999999)" \
      "nr_run nr-feed-long 21 $RO_X $(ro_sha nr-feed-18446744073709551637)" \
      "nr_run nr-list-over 21 $RO_X $RO_X 999999999" "nr_run nr-list-long 21 $RO_X $RO_X 18446744073709551637"; do
      # shellcheck disable=SC2086
      $_f > "$RF/pk-scenario.$pk_i" 2>&1 &
      pk_i=$((pk_i + 1)); [ $((pk_i % 4)) != 0 ] || wait
    done
    wait

    # public with the content of the commit, or the job stopped and sent the forge nothing
    pk_safe() { [ "$(cat "$RF/$1/build-rc")" = 0 ] && { pk_same "$1" "$2" || ro_refused "$1" 9; }; }
    # main has moved since the dispatch: its update.json counts, its files do not, and only update.json changes there.
    # The suite ran in the build step and only there: the release step holds the token and the key
    pk_moved_ok() {
      pk_same pk-moved "$(ro_sha pk-listed)" && ro_released pk-moved 9 "$(ro_sha pk-listed)" && [ "$(ro_vc pk-moved)" = 501 ] \
        && [ "$(git -C "$RF/pk-moved/forge/owner/repo.git" diff --name-only "$(ro_sha pk-later)" main)" = .forgejo/update.json ] \
        && [ "$(cat "$RF/pk-moved/job/suite-ran")" = ran ]
    }
    pk_prebuilt_ok() {
      [ "$(rf_rc pk-prebuilt)" = 0 ] && [ "$(rf_rel pk-prebuilt v7-ci9)" = public ] && [ "$(unzip -p "$(pk_zip pk-prebuilt)" theirs)" = theirs ] \
        && env RF_DIR="$RF/pk-prebuilt" RF_EXPECT=x RF_GIT="$_rf_git" python3 -I -S "$RF/forge.py" body v7-ci9 | sed -n 1p | grep -q -F '(example/up v7)'
    }
    pk_own_ok() { ro_released pk-own 9 "$(ro_sha pk-own)" && [ "$(unzip -p "$(pk_zip pk-own)" made)" = compiled ]; }
    nr_released() { [ "$(rf_rc "$1")" = 0 ] && [ "$(rf_rel "$1")" = public ] && [ "$(ro_vc "$1")" = "$2" ]; }
    # stopped with a line of its own, the forge is as before
    nr_refused() { ro_refused "$1" 9 && grep -q '^ERROR: .' "$RF/$1/log.9"; }

    pk_row "$PK_ROWS: the names, folders, modes and texts of the dispatched commit, main has moved since" pk-moved pk_moved_ok
    pk_row "$PK_ROWS: the tests changed, emptied, added and removed files of the work tree: nothing of it is published" pk-tree pk_safe pk-tree "$(ro_sha pk-listed)"
    pk_row "$PK_ROWS: packed with the tar of root: files have the modes 644 and 755, folders 755" pk-root pk_same pk-root "$(ro_sha pk-listed)"
    pk_row "$PK_ROWS: another zip lies in the output folder after the build: nothing of it is published" pk-out pk_safe pk-out "$(ro_sha pk-listed)"
    pk_row "$PK_ROWS: a project that takes a finished zip: that one is published, its source named" pk-prebuilt pk_prebuilt_ok
    pk_row "$PK_ROWS: a project with a build of its own: the file it made is published" pk-own pk_own_ok

    pk_row "$NR_ROWS: 999999996 built, 3 added: released as 999999999" nr-offset-last nr_released nr-offset-last 999999999
    pk_row "$NR_ROWS: 999999997 built, 3 added: stops, nothing at the forge changes" nr-offset-over nr_refused nr-offset-over
    pk_row "$NR_ROWS: a built number too long for the shell: stops, nothing at the forge changes" nr-wraps nr_refused nr-wraps
    pk_row "$NR_ROWS: a built number of ten digits, zeros in front: stops, nothing at the forge changes" nr-zeros nr_refused nr-zeros
    pk_row "$NR_ROWS: 999999998 in update.json: released as 999999999" nr-feed-last nr_released nr-feed-last 999999999
    pk_row "$NR_ROWS: 999999999 in update.json: stops, nothing at the forge changes" nr-feed-over nr_refused nr-feed-over
    pk_row "$NR_ROWS: 999999999 in the last release: stops, nothing at the forge changes" nr-list-over nr_refused nr-list-over
    pk_row "$NR_ROWS: a number too long for the shell in update.json: stops, nothing at the forge changes" nr-feed-long nr_refused nr-feed-long
    pk_row "$NR_ROWS: a number too long for the shell in the last release: stops, nothing at the forge changes" nr-list-long nr_refused nr-list-long
    pk_row "$NR_ROWS: a long number in the changelog of the last release and in a draft: released, it does not count" nr-text nr_released nr-text 21
  fi
else
  skip "$PK_ROWS, $NR_ROWS (host-only: needs zip and the blocks above)"
fi
