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
# test user may well be the build uid, and `kill -9 -1` would end this session).
if [ "$ASH_ONLY" = 1 ] || ! command -v bash >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    skip "module-ci.sh build step (host-only: needs bash and git)"
else
    BW="$(mktemp -d "$TUC_WORK/case.XXXXXX")"; mkdir -p "$BW/bin"
    cat > "$BW/bin/setpriv" <<'EOF'
#!/bin/sh
case " $* " in *" kill "*) echo "kill-requested $*" >> "$SETPRIV_LOG"; exit 0 ;; esac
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
        : > "$_b/setpriv.log"
        if [ "$(PATH="$BW/bin:$PATH" command -v setpriv)" != "$BW/bin/setpriv" ]; then
            ko "build step $1: setpriv stub not first on PATH, not run"; return
        fi
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SETPRIV_LOG="$_b/setpriv.log" SERVER_URL=https://forge.invalid \
            REPOSITORY=owner/repo BASE_SHA="$(git rev-parse HEAD)" bash .forgejo/module-ci.sh build "$_b") > "$_b/out.log" 2>&1 || _rc=$?
        if [ "$1" = ok ]; then _want=0; [ -f "$_b/.ci-out/module.zip" ] && _res=zip || _res=missing
        else _want=1; grep -q "stub build failed" "$_b/out.log" && _res=stub-failure || _res=missing; fi
        if [ "$([ "$_rc" = 0 ] && echo 0 || echo 1)" = "$_want" ] && [ "$_res" != missing ] \
            && ! grep -q "unbound variable" "$_b/out.log" && grep -q 'kill-requested .*--reuid=1000 .*kill -9 -1' "$_b/setpriv.log"; then
            ok "module-ci.sh build step $1: exit as expected, build user's processes killed"
        else
            ko "module-ci.sh build step $1 (rc=$_rc, $_res, kills: $(grep -c kill-requested "$_b/setpriv.log")): $(tail -n 2 "$_b/out.log" | tr '\n' ' ')"
        fi
    }
    build_step ok
    build_step failed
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
        (cd "$_b" && env PATH="$BW/bin:$PATH" SETPRIV_LOG="$_b/setpriv.log" SERVER_URL=https://forge.invalid \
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
        _rc=0
        (cd "$_b" && env PATH="$BW/bin:$PATH" SETPRIV_LOG="$_b/setpriv.log" TMPDIR="$BW/fc-$1-tmp" SERVER_URL=https://forge.invalid \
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
            && grep -q 'kill-requested .*--reuid=1000 .*kill -9 -1' "$_b/setpriv.log"; then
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
        (cd "$_b" && env PATH="$BW/bin:$PATH" SETPRIV_LOG="$_b/setpriv.log" SERVER_URL=https://forge.invalid \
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
        (cd "$_b" && env PATH="$BW/bin:$PATH" SETPRIV_LOG="$_b/setpriv.log" SERVER_URL=https://forge.invalid \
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
