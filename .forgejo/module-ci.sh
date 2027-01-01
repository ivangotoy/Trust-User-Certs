#!/usr/bin/env bash
# KernelSU module release pipeline (this repository's own copy).
#
#   module-ci.sh build <workdir>    no forge token: check that upstream is merged, build the zip
#                                   (the build runs as an unprivileged user)
#   module-ci.sh release <workdir>  forge token: pack the dispatched commit (PACK_PATHS, else the zip of
#                                   the build), version + updateJson into the zip, release text
#                                   (changelog link, commits since the previous release),
#                                   Ed25519 signature <zip>.sig (key RELEASE_SIGN_KEY, checked with
#                                   the public key committed at SIGN_PUB), draft -> upload zip and
#                                   signature -> download back and verify -> publish -> commit update.json
#                                   -> push mirror sync request
# The release step runs this script and the config as fetched from the dispatched
# commit, never the copies in the build workspace. A failure before publish
# deletes the draft once the forge confirms it is still one, and the tag a refused publish
# left (a lost reply to the draft or the publish request is logged instead). The draft of a job that
# was killed stays: the next run names it in its log. A commit older than that of the newest release
# stops before anything is published.
# The release builds the dispatched commit as it is: upstream
# commits that are not in it stop the build (merge and review them in main first), so no
# upstream code reaches a release unreviewed.
#
# Per-repo settings: .forgejo/module-ci.conf (sourced shell)
#   UPSTREAM_URL, UPSTREAM_BRANCH   upstream that must be merged into main before a release ("" = none)
#   ZIP_PREFIX                      release zip name prefix
#   PACK_PATHS                      what the zip holds, for pack_paths in build(); the release step packs
#                                   it again from its own clone ("" = the zip of the build is released)
#   VERSION_CODE_FLOOR              lowest versionCode allowed to release
#   VERSION_CODE_OFFSET             added to the built versionCode (default 0); the release is then
#                                   raised to one above the update.json at main's tip and every
#                                   published release (their body line "versionCode N") when not above them
#   UPDATE_JSON_PATH                update.json path in main (default .forgejo/update.json)
#   SYNC_ROOT_PROP                  fork-owned module.prop in main kept at the released version
#   CHANGELOG_PATH                  changelog file in the tree ("" = none); its section headed
#                                   "... after <last released version>" goes into the release body
#   build()                         runs in the tree, leaves the module zip at "$OUT/module.zip"
#   prebuilt()                      instead of the upstream check + build: puts an upstream release zip at
#                                   "$OUT/module.zip" and a one-line source note in "$OUT/upstream-desc"
#   release_files()                 optional, release step: writes extra fork-only files for the
#                                   update.json commit (in-app update feeds) and lists them in
#                                   RELEASE_FILES; sees VERSION VC TAG ZIP_NAME ZIP_URL ZIP_SHA ZIP_SIZE
#                                   BUILT_VERSION SRC_SHA BODY CHANGELOG_URL UPDATE_URL
set -euo pipefail
# git has no timeout of its own: a fetch/clone/push whose server stops sending fails after
# 60 s below 1 KiB/s instead of holding the runner until the job timeout (values set by the
# caller are kept)
export GIT_HTTP_LOW_SPEED_LIMIT="${GIT_HTTP_LOW_SPEED_LIMIT:-1024}" GIT_HTTP_LOW_SPEED_TIME="${GIT_HTTP_LOW_SPEED_TIME:-60}"

# bash hands environment entries whose names are no shell identifier (X-TOKEN=...) to every child
# and cannot unset them: release mode starts once more with those entries removed (names only, never
# values, in argv); MCI_ENV_CLEAN stops a second round
if [ "${1:-}" = release ] && [ -z "${MCI_ENV_CLEAN:-}" ]; then
    MCI_UNSET=()
    while IFS= read -r -d '' e; do
        [[ "${e%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || MCI_UNSET+=("--unset=${e%%=*}")
    done < "/proc/$$/environ"
    [ "${#MCI_UNSET[@]}" -eq 0 ] || exec env "${MCI_UNSET[@]}" MCI_ENV_CLEAN=1 "$BASH" "$0" "$@"
fi
MODE="${1:?mode}"; WORK="$(cd "${2:?workdir}" && pwd)"
: "${SERVER_URL:?}" "${REPOSITORY:?}" "${BASE_SHA:?}"
BUILD_UID=1000
OUT="$WORK/.ci-out"
export GIT_AUTHOR_NAME="Ivan Angelov" GIT_AUTHOR_EMAIL="ivangotoy@gmail.com"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
# first value of a key; the reader takes all its input (head would leave sed to die of SIGPIPE under pipefail)
prop_get() { sed -n "s/^$1=//p" "$2" | sed -n 1p | tr -d '\r'; }
sha() { sha256sum "$1" | cut -d' ' -f1; }
sedq() { printf '%s' "$1" | sed 's/[\\|&]/\\&/g'; }  # text for the replacement of a s|...|...| command
jget() { python3 -I -c 'import json,sys;d=json.load(sys.stdin)
for k in sys.argv[1].split("."): d=d[int(k)] if k.isdigit() else d[k]
print(d)' "$1"; }
# versionCode of an update.json on stdin: an integer, else an error
feed_vc() { python3 -I -c 'import json,sys
try: d=json.load(sys.stdin)
except ValueError: sys.exit("update.json is not JSON")
v=d.get("versionCode") if isinstance(d,dict) else None
if type(v) is not int or v<0: sys.exit("update.json versionCode is not an integer")
print(v)'; }
# highest versionCode of the published releases in a forge release list on stdin (JSON): from
# the body line "versionCode N" (drafts and bodies without it are not counted, 0 when none
# has one); not a list: an error
release_vc() { python3 -I -c 'import json,re,sys
try: d=json.load(sys.stdin)
except ValueError: sys.exit("release list is not JSON")
if not isinstance(d,list): sys.exit("release list is not a list")
best=0
for r in d:
    if not isinstance(r,dict) or r.get("draft") is not False: continue
    m=re.search(r"^versionCode ([0-9]+)\r?$", re.split(r"\r?\n[ \t]*\r?\n", str(r.get("body") or ""), maxsplit=1)[0], re.M)
    if m: best=max(best,int(m.group(1)))
print(best)'; }
# from the same list: the tag of the published release of this job with the highest versionCode (one made by
# hand, for a tag of the original project too, is not counted); the drafts of this job are named in the log
release_tag() { python3 -I -c 'import json,re,sys
best=0; tag=""
for r in json.load(sys.stdin):
    m=re.match(r"Built by module-release #.*\nversionCode ([0-9]+)", str(r.get("body") or ""))
    if not m: continue
    if r.get("draft") is not False: print("==> draft release %s (%s) of an earlier run is still there: check it by hand" % (r["id"],r["tag_name"]), file=sys.stderr)
    elif int(m.group(1))>best: best=int(m.group(1)); tag=r["tag_name"]
print(tag)'; }
pack_paths() { (cd "$WORK" && zip -qr9 -X "$OUT/module.zip" "$@" -x '*/.gitkeep'); }
load_conf() {
    UPSTREAM_URL="" UPSTREAM_BRANCH="" ZIP_PREFIX="${REPOSITORY#*/}" VERSION_CODE_FLOOR=0 VERSION_CODE_OFFSET=0
    UPDATE_JSON_PATH=".forgejo/update.json" SYNC_ROOT_PROP="" CHANGELOG_PATH="" PACK_PATHS=""
    . "$1"
}

if [ "$MODE" = build-user ]; then
    # unprivileged part of the build step
    cd "$WORK"; load_conf .forgejo/module-ci.conf
    if declare -F prebuilt >/dev/null; then prebuilt; else build; fi
    exit 0
fi

if [ "$MODE" = build ]; then
    cd "$WORK"; load_conf .forgejo/module-ci.conf
    rm -rf "$OUT"; mkdir -p "$OUT"
    git checkout -q -B main "$BASE_SHA"
    printf '.ci-out/\n.ci-home/\n' >> .git/info/exclude
    DESC=""
    if ! declare -F prebuilt >/dev/null && [ -n "$UPSTREAM_URL" ]; then
        # nothing is merged here: upstream code is released only after it was merged (and
        # reviewed) in main
        log "checking $UPSTREAM_URL $UPSTREAM_BRANCH"
        git fetch -q "$UPSTREAM_URL" "$UPSTREAM_BRANCH"
        UP_SHA="$(git rev-parse FETCH_HEAD)"
        git merge-base --is-ancestor "$UP_SHA" HEAD \
            || die "upstream has new commits: merge and review them in main first ($UPSTREAM_BRANCH ${UP_SHA:0:12})"
        UP_NAME="${UPSTREAM_URL#https://github.com/}"; UP_NAME="${UP_NAME%.git}"
        DESC="$UP_NAME@$UPSTREAM_BRANCH ${UP_SHA:0:12}"
    fi
    mkdir -p "$WORK/.ci-home"
    chown -R "$BUILD_UID:$BUILD_UID" "$WORK" "$OUT"
    # The runner applies this step's file-command files (GITHUB_ENV, GITHUB_PATH, ...) to the steps
    # after it, the Release step with the forge token and the signing key among them, and creates them
    # writable by everyone: a BASH_ENV or PATH line from the build user would run its code there as
    # root. They are made writable by their owner only, and must be as they were after the build
    # (copies in a directory only root reads).
    FC_VARS="GITHUB_ENV GITHUB_PATH GITHUB_OUTPUT GITHUB_STATE GITHUB_STEP_SUMMARY"
    FC_SAVE="$(mktemp -d)"
    fc_locked=""
    for v in $FC_VARS; do
        f="${!v:-}"
        [ -n "$f" ] && { [ -e "$f" ] || [ -L "$f" ]; } || continue
        [ -f "$f" ] && [ ! -L "$f" ] || die "$v $f is not a regular file"
        chmod go-w "$f"; cp "$f" "$FC_SAVE/$v"
        fc_locked="$fc_locked $v=$(stat -c %a "$f")"
    done
    log "file-command files locked for the build:${fc_locked:- none}"
    log "building $BASE_SHA as uid $BUILD_UID"
    # The build user gets exactly the variables below. The signing secrets go by environment only,
    # never as argv (an `env -i NAME=value` argv is readable in /proc by other local users): take
    # the export off every other variable (not unset: the caller may export a name this script uses,
    # such as WORK, OUT or BUILD_UID), export these with the builtin, and let env(1) drop by name
    # whatever bash cannot un-export (names that are not identifiers, exported functions).
    (   keep=" PATH JAVA_HOME JAVA_HOME_21 JAVA_HOME_26 SIGN_KEYSTORE_B64 SIGN_KEY_ALIAS SIGN_STORE_PASSWORD SIGN_KEY_PASSWORD SERVER_URL REPOSITORY BASE_SHA GIT_HTTP_LOW_SPEED_LIMIT GIT_HTTP_LOW_SPEED_TIME "
        drop=()
        for v in $(compgen -e); do
            case "$keep" in *" $v "*) ;; *) export -n "$v" 2>/dev/null || drop+=(-u "$v") ;; esac
        done
        while IFS= read -r -d '' e; do
            [[ "${e%%=*}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || drop+=(-u "${e%%=*}")
        done < "/proc/$BASHPID/environ"
        export PATH GIT_HTTP_LOW_SPEED_LIMIT GIT_HTTP_LOW_SPEED_TIME HOME="$WORK/.ci-home" LANG=C.UTF-8 GRADLE_USER_HOME=/ci/gradle \
            JAVA_HOME="${JAVA_HOME:-}" JAVA_HOME_21="${JAVA_HOME_21:-}" JAVA_HOME_26="${JAVA_HOME_26:-}" \
            ANDROID_HOME=/opt/android-sdk ANDROID_SDK_ROOT=/opt/android-sdk \
            SIGN_KEYSTORE_B64="${SIGN_KEYSTORE_B64:-}" SIGN_KEY_ALIAS="${SIGN_KEY_ALIAS:-}" \
            SIGN_STORE_PASSWORD="${SIGN_STORE_PASSWORD:-}" SIGN_KEY_PASSWORD="${SIGN_KEY_PASSWORD:-}" \
            SERVER_URL="$SERVER_URL" REPOSITORY="$REPOSITORY" BASE_SHA="$BASE_SHA" OUT="$OUT"
        exec env ${drop[@]+"${drop[@]}"} setpriv --reuid="$BUILD_UID" --regid="$BUILD_UID" --clear-groups \
            bash "$WORK/.forgejo/module-ci.sh" build-user "$WORK"
    ) || build_rc=$?
    # nothing the build user started outlives the build, whether it failed or not
    # With the "--": the kill of procps-ng 4.0.4 (Ubuntu) refuses "-9 -1". A failure stops the step below
    # env -i: what still runs can read the environment of this process, the job's automatic token is in the step's
    kill_rc=0
    env -i PATH="$PATH" setpriv --reuid="$BUILD_UID" --regid="$BUILD_UID" --clear-groups kill -9 -- -1 || kill_rc=$?
    fc_bad=""
    for v in $FC_VARS; do
        f="${!v:-}"
        [ -n "$f" ] || continue
        if [ -e "$FC_SAVE/$v" ]; then
            [ -f "$f" ] && [ ! -L "$f" ] && cmp -s "$f" "$FC_SAVE/$v" || fc_bad="$fc_bad $v"
        elif [ -e "$f" ] || [ -L "$f" ]; then
            fc_bad="$fc_bad $v"
        fi
    done
    rm -rf "$FC_SAVE"
    [ -z "$fc_bad" ] || die "the build changed$fc_bad: no release"
    [ "${build_rc:-0}" = 0 ] || die "build failed"
    [ "$kill_rc" = 0 ] || die "cannot end the processes of the build user (exit $kill_rc): the next step would run beside them"
    # OUT belonged to the build user until the kill above: a link left in it would turn the read
    # and the write below into root's read or write of any file. Only a real directory and,
    # for each name, nothing or a regular file with no other name (a hard link is another
    # file's content under this name) are used.
    [ -d "$OUT" ] && [ ! -L "$OUT" ] || die "$OUT is not a directory"
    for f in module.zip upstream-desc desc; do
        [ ! -L "$OUT/$f" ] && { [ ! -e "$OUT/$f" ] || { [ -f "$OUT/$f" ] && [ "$(stat -c %h "$OUT/$f")" = 1 ]; }; } \
            || die "$OUT/$f is not a regular file with a single link"
    done
    [ -f "$OUT/module.zip" ] || die "build left no $OUT/module.zip"
    # only prebuilt() names the source itself: from any other build it is a text of the code that ran there
    declare -F prebuilt >/dev/null && [ -f "$OUT/upstream-desc" ] && DESC="$(head -n1 "$OUT/upstream-desc")"
    printf '%s\n' "$DESC" > "$OUT/desc"
    log "build done"
    exit 0
fi

[ "$MODE" = release ] || die "unknown mode $MODE"
: "${RELEASE_TOKEN:?}" "${RUN_NUMBER:?}"
# the token stays a shell variable: no child process (curl, git, python3, unzip) gets it in its
# environment
# nor does the forge's automatic token (FORGEJO_TOKEN, GITHUB_TOKEN, in every step's environment),
# which is not used here at all: every *TOKEN* variable loses its export
for v in $(compgen -e); do case "$v" in *TOKEN*) export -n "$v" ;; esac; done
# the release signing key (one-line base64 of an Ed25519 private key PEM): none, no release. It stays a
# shell variable like the token and reaches a file only for the openssl call
: "${RELEASE_SIGN_KEY:?the release signing key is missing: no release without a signature}"
export -n RELEASE_SIGN_KEY
SIGN_PUB=release-signing.pub
API="$SERVER_URL/api/v1/repos/$REPOSITORY"
# The token never goes into argv: curl reads the header from a 0600 file that is removed
# on exit, git gets it through GIT_CONFIG_* environment variables
AUTH_DIR="$(mktemp -d)"
trap 'rm -rf "$AUTH_DIR"' EXIT
AUTH_H="$AUTH_DIR/header"
(umask 077; printf 'Authorization: token %s\n' "$RELEASE_TOKEN" > "$AUTH_H")
auth() { printf 'Authorization: token %s' "$RELEASE_TOKEN"; }
# Only reads are retried: a retried POST/PATCH/DELETE can repeat a change the forge made. Their answer goes
# through a file, which curl empties before the next try: a pipe would keep the text of the refused one too
api() {
    local m="$1" p="$2" body="$AUTH_DIR/body" rc=0; shift 2
    : > "$body"
    case "$m" in GET|HEAD) set -- --retry 3 --retry-all-errors --output "$body" "$@" ;; esac
    curl -sS --connect-timeout 30 --max-time 600 --fail-with-body -X "$m" -H "@$AUTH_H" "$@" "$API$p" || rc=$?
    cat "$body"
    return "$rc"
}
http_code() { curl -sS --connect-timeout 30 --max-time 600 -o /dev/null -w '%{http_code}' -H "@$AUTH_H" "$API$1"; }
git_auth() {
    (n="${GIT_CONFIG_COUNT:-0}"
     export GIT_CONFIG_COUNT=$((n + 1)) "GIT_CONFIG_KEY_$n=http.extraHeader" "GIT_CONFIG_VALUE_$n=$(auth)"
     git "$@")
}

REL="$(pwd)/rel"
rm -rf "$REL"; mkdir -p "$REL"
git_auth clone -q --branch main "$SERVER_URL/$REPOSITORY.git" "$REL/repo"
cd "$REL/repo"
git cat-file -e "$BASE_SHA^{commit}" && git merge-base --is-ancestor "$BASE_SHA" HEAD || die "base $BASE_SHA not in main"
git show "$BASE_SHA:.forgejo/module-ci.conf" > "$REL/module-ci.conf"
load_conf "$REL/module-ci.conf"

# build results are data owned by the build user: regular files only, checked before use.
# The release is of the dispatched commit itself (the build merges nothing): no sha is read
# from the build
regular() { [ -f "$1" ] && [ ! -L "$1" ] || die "$1 is not a regular file"; }
regular "$OUT/desc"; regular "$OUT/module.zip"
SRC_SHA="$BASE_SHA"
# sed reads to the end: a reader that exits after the first line (head -n1) can kill the writer with
# SIGPIPE, and pipefail would stop the release on it
DESC="$(head -c 200 "$OUT/desc" | sed -n 1p | tr -cd '[:print:]')"
if [ -n "$PACK_PATHS" ]; then
    # not the zip of the build: its user ran the tests and could change the work tree and OUT
    git worktree add -q --detach "$REL/tree" "$SRC_SHA"
    WORK="$REL/tree" OUT="$REL" pack_paths $PACK_PATHS
else
    cp "$OUT/module.zip" "$REL/module.zip"
fi

# version and updateJson inside the zip
unzip -p "$REL/module.zip" module.prop > "$REL/built.prop" || die "zip has no module.prop at its root"
BUILT_VERSION="$(prop_get version "$REL/built.prop")"
BUILT_VC="$(prop_get versionCode "$REL/built.prop")"
# nine digits at most, here and below: root managers hold the number in 32 bits, no phone is offered one after the
# largest of them, and a longer one wraps in the shell
case "$BUILT_VC" in ''|*[!0-9]*|??????????*) die "built versionCode '$BUILT_VC' is not a number of at most nine digits" ;; esac
VERSION="$(printf '%s' "$BUILT_VERSION" | sed -E 's/-(fork|ci)[0-9]+$//')-ci$RUN_NUMBER"
VC=$((BUILT_VC + VERSION_CODE_OFFSET))
# Never at or below what is already offered: the update.json at main's tip (this clone) and the
# published releases. Read before anything is published; one that cannot be read stops here.
LAST_VC=0
if git cat-file -e "HEAD:$UPDATE_JSON_PATH" 2>/dev/null; then
    LAST_VC="$(git show "HEAD:$UPDATE_JSON_PATH" | feed_vc)" || die "$UPDATE_JSON_PATH on main has no integer versionCode"
fi
REL_LIST="$(api GET "/releases?limit=50")" || die "cannot read the release list"
REL_VC="$(printf '%s' "$REL_LIST" | release_vc)" || die "cannot read the release list"
case "$LAST_VC" in ''|*[!0-9]*|??????????*) die "versionCode '$LAST_VC' of $UPDATE_JSON_PATH is not a number of at most nine digits" ;; esac
case "$REL_VC" in ''|*[!0-9]*|??????????*) die "versionCode '$REL_VC' of the release list is not a number of at most nine digits" ;; esac
[ "$REL_VC" -le "$LAST_VC" ] || LAST_VC=$REL_VC
if [ "$VC" -le "$LAST_VC" ]; then
    log "versionCode $VC is not above $LAST_VC (update.json on main or a published release): using $((LAST_VC + 1))"
    VC=$((LAST_VC + 1))
fi
[ "$VC" -le 999999999 ] || die "versionCode $VC is above 999999999"
[ "$VC" -ge "$VERSION_CODE_FLOOR" ] || die "versionCode $VC is below the floor $VERSION_CODE_FLOOR"
# A re-run keeps its commit: one without the work of the newest release would be offered to the phones as
# its update. Older is a commit before the released one, or one of a side branch that main merged later
REL_TAG="$(printf '%s' "$REL_LIST" | release_tag)" || die "cannot read the release list"
if [ -n "$REL_TAG" ]; then
    REL_SHA="$(git rev-parse -q --verify "refs/tags/$REL_TAG^{commit}")" || die "no tag $REL_TAG of the newest release in the clone"
    if ! git merge-base --is-ancestor "$REL_SHA" "$SRC_SHA" \
        && { git merge-base --is-ancestor "$SRC_SHA" "$REL_SHA" || git merge-base --is-ancestor "$REL_SHA" HEAD; }; then
        die "commit ${SRC_SHA:0:12} is older than ${REL_SHA:0:12} of the newest release $REL_TAG: start a new run on main"
    fi
fi
TAG="$(printf '%s' "$VERSION" | sed -E 's/[^A-Za-z0-9._-]+/-/g; s/-+/-/g; s/^-//; s/-$//')"
case "$TAG" in v*) ;; *) TAG="v$TAG" ;; esac
ZIP_NAME="$ZIP_PREFIX-$TAG.zip"
UPDATE_URL="$SERVER_URL/$REPOSITORY/raw/branch/main/$UPDATE_JSON_PATH"
ZIP_URL="$SERVER_URL/$REPOSITORY/releases/download/$TAG/$ZIP_NAME"
CHANGELOG_URL=""
if [ -n "$CHANGELOG_PATH" ] && git cat-file -e "$SRC_SHA:$CHANGELOG_PATH" 2>/dev/null; then
    CHANGELOG_URL="$SERVER_URL/$REPOSITORY/raw/commit/$SRC_SHA/$CHANGELOG_PATH"
fi
log "version $VERSION versionCode $VC tag $TAG"

python3 -I - "$REL/module.zip" "$REL/$ZIP_NAME" "$VERSION" "$VC" "$UPDATE_URL" <<'PY'
import hashlib, sys, zipfile
src, dst, version, vc, url = sys.argv[1:]
zin = zipfile.ZipFile(src)
lines, seen = [], set()
for line in zin.read("module.prop").decode().splitlines():
    k = line.split("=", 1)[0]
    if k in ("version", "versionCode", "updateJson"):
        if k in seen:
            continue
        seen.add(k)
        line = f"{k}=" + {"version": version, "versionCode": vc, "updateJson": url}[k]
    lines.append(line)
for k, v in (("version", version), ("versionCode", vc), ("updateJson", url)):
    if k not in seen:
        lines.append(f"{k}={v}")
prop = ("\n".join(lines) + "\n").encode()
# install-time checks that pin module.prop (module.prop.sha256, verify scripts listing
# its sha256) are updated by replacing the old hash wherever an entry holds it
old_h = hashlib.sha256(zin.read("module.prop")).hexdigest().encode()
new_h = hashlib.sha256(prop).hexdigest().encode()
with zipfile.ZipFile(dst, "w") as zout:
    for info in zin.infolist():
        data = zin.read(info)
        if info.filename == "module.prop":
            data = prop
        elif old_h in data:
            data = data.replace(old_h, new_h)
            print(f"==> module.prop hash updated in {info.filename}", file=sys.stderr)
        zi = zipfile.ZipInfo(info.filename, info.date_time)
        zi.compress_type, zi.external_attr, zi.create_system = info.compress_type, info.external_attr, info.create_system
        zout.writestr(zi, data, compresslevel=9 if info.compress_type == zipfile.ZIP_DEFLATED else None)
# every <file>.sha256 entry must hold the hash of <file>
z = zipfile.ZipFile(dst)
names = set(z.namelist())
for n in names:
    if n != "module.prop" and old_h != new_h and old_h in z.read(n):
        sys.exit(f"{n} still holds the old module.prop hash")
for n in names:
    if n.endswith(".sha256") and n[:-7] in names:
        want = z.read(n).decode().split()[0].strip()
        got = hashlib.sha256(z.read(n[:-7])).hexdigest()
        if want != got:
            sys.exit(f"sidecar {n} does not match {n[:-7]}")
PY
ZIP="$REL/$ZIP_NAME"
unzip -tq "$ZIP" >/dev/null || die "zip test failed"
[ "$(unzip -p "$ZIP" module.prop | prop_get updateJson /dev/stdin)" = "$UPDATE_URL" ] || die "updateJson not set"
ZIP_SHA="$(sha "$ZIP")"
log "zip $ZIP_NAME sha256 $ZIP_SHA"

# detached signature, checked with the public key of the released commit before anything is published
SIG_NAME="$ZIP_NAME.sig"
git show "$SRC_SHA:$SIGN_PUB" > "$REL/sign.pub" || die "no public key $SIGN_PUB in $SRC_SHA"
(umask 077; printf '%s' "$RELEASE_SIGN_KEY" | base64 -d > "$AUTH_DIR/sign.pem") || { rm -f "$AUTH_DIR/sign.pem"; die "the release signing key is not base64"; }
openssl pkeyutl -sign -rawin -inkey "$AUTH_DIR/sign.pem" -in "$ZIP" -out "$REL/$SIG_NAME" || { rm -f "$AUTH_DIR/sign.pem"; die "signing failed"; }
rm -f "$AUTH_DIR/sign.pem"
openssl pkeyutl -verify -rawin -pubin -inkey "$REL/sign.pub" -in "$ZIP" -sigfile "$REL/$SIG_NAME" >/dev/null \
    || die "the signature does not verify with $SIGN_PUB: key and public key do not match"
log "signed $SIG_NAME"

RELEASE_ID="" PUBLISHED=0 DRAFT_REQUESTED=0
cleanup() {
    rc=$?
    if [ "$rc" -ne 0 ] && [ -z "$RELEASE_ID" ] && [ "$DRAFT_REQUESTED" = 1 ]; then
        # a rejected request, or one the forge applied with its reply lost: no id to delete by
        log "failure: the draft request for $TAG failed or its reply was lost; the forge may hold that draft: check it by hand"
    fi
    if [ "$rc" -ne 0 ] && [ -n "$RELEASE_ID" ] && [ "$PUBLISHED" != 1 ]; then
        # a publish PATCH whose reply was lost may still have been applied: delete only a confirmed draft
        draft="$(api GET "/releases/$RELEASE_ID" | jget draft || true)" tag=""
        # after the publish request only when the forge itself refused it: behind a 502/504 of a proxy or a lost
        # answer it may still finish it. It makes the tag first: one at the built commit is this run's (there was
        # none before the draft) and goes too, or the next release would take it for the previous one
        if [ "$draft" = True ] && [ -e "$AUTH_DIR/publish" ]; then
            case "$(cat "$AUTH_DIR/publish")" in
                500|4??) tag="$(git_auth ls-remote origin "refs/tags/$TAG")" || draft="True, tag $TAG unreadable" ;;
                *) draft="True, the forge may still publish $TAG" ;;
            esac
        fi
        if [ "$draft" = True ]; then
            log "failure before publish: deleting draft release $RELEASE_ID"
            { api DELETE "/releases/$RELEASE_ID" && { [ "${tag%%[[:space:]]*}" != "$SRC_SHA" ] || api DELETE "/tags/$TAG"; }; } >/dev/null \
                || log "failure: release $RELEASE_ID or its tag $TAG may still be there: check both by hand"
        else
            log "failure: release $RELEASE_ID not deleted (draft state '${draft:-unreadable}'): check it by hand"
        fi
    fi
    rm -rf "$AUTH_DIR"
    exit "$rc"
}
trap cleanup EXIT

# draft release, upload, download back, verify
[ "$(http_code "/releases/tags/$TAG")" = 404 ] || die "release $TAG exists (or the check failed)"
[ "$(http_code "/tags/$TAG")" = 404 ] || die "tag $TAG exists (or the check failed)"
BODY="$(printf 'Built by module-release #%s from %s (%s).\nversionCode %s\nsha256 %s  %s\nupdateJson %s' \
    "$RUN_NUMBER" "${SRC_SHA:0:12}" "${DESC:-fork main}" "$VC" "$ZIP_SHA" "$ZIP_NAME" "$UPDATE_URL")"
# after the lines other tools parse: the changelog link, then what changed since the previous release
# (the newest v* tag that is an ancestor of the released commit; the CI's own update.json commits are
# left out). Every listed subject starts with "- ", so none can pass for a parsed line.
PREV_TAG="$(git describe --tags --abbrev=0 --match 'v*' "$SRC_SHA" 2>/dev/null || true)"
CHANGES=""
[ -z "$PREV_TAG" ] || CHANGES="$(git log --no-merges --format='- %s' "$PREV_TAG..$SRC_SHA" | { grep -v '^- update\.json: ' || true; })"
[ -z "$CHANGELOG_URL" ] || BODY="$BODY"$'\n'"Changelog: $CHANGELOG_URL"
# how to check the zip's signature, after a blank line (the parsed lines are only read above it)
BODY="$BODY"$'\n\n'"Signature: verify $SIG_NAME with $SIGN_PUB from the repository (OpenSSL 3.0 or newer): \`openssl pkeyutl -verify -rawin -pubin -inkey $SIGN_PUB -in $ZIP_NAME -sigfile $SIG_NAME\`"
[ -z "$CHANGES" ] || BODY="$BODY"$'\n\n'"Changes since $PREV_TAG:"$'\n'"$CHANGES"
# notes - the section of CHANGELOG_PATH at SRC_SHA headed "... after <V>", V the version
# main's UPDATE_JSON_PATH names (the last release), up to the next heading or "---", cut
# (at a whole character) where it would take more than 60000 characters JSON-escaped:
# the body goes to python3 and, escaped in the request, to curl as one argument each, and
# Linux refuses one over 128 KiB (a non-ASCII character is 6 escaped, 3 UTF-8 bytes);
# nothing when there is no such section or it cannot be read
notes() {
    local prev
    [ -n "$CHANGELOG_PATH" ] || return 0
    prev="$(git show "HEAD:$UPDATE_JSON_PATH" 2>/dev/null | python3 -I -c 'import json,sys
d=json.load(sys.stdin); v=d.get("version") if isinstance(d,dict) else None
print(v if isinstance(v,str) else "")')" || return 0
    [ -n "$prev" ] || return 0
    git show "$SRC_SHA:$CHANGELOG_PATH" 2>/dev/null | python3 -I -c 'import json,re,sys
want=re.compile(r"#{2,6} .* after "+re.escape(sys.argv[1])+r"[ \t]*")
out=None
for line in sys.stdin.read().splitlines():
    if out is None:
        if want.fullmatch(line): out=[line]
    elif re.match(r"#{1,6} |---[ \t]*$", line): break
    else: out.append(line)
if out:
    s="\n".join(out).strip(); n=0
    for i,c in enumerate(s):
        n+=len(json.dumps(c))-2
        if n>60000: s=s[:i]; break
    print(s)' "$prev"
}
# this release's changelog section after a blank line (the release list's versionCode lines are read
# only above it)
NOTES="$(notes)" || NOTES=""
[ -z "$NOTES" ] || BODY="$BODY"$'\n\n'"$NOTES"
REQ="$(python3 -I -c 'import json,sys;print(json.dumps({"tag_name":sys.argv[1],"target_commitish":"main","name":sys.argv[2],"body":sys.argv[3],"draft":True}))' "$TAG" "$ZIP_PREFIX $VERSION" "$BODY")"
DRAFT_REQUESTED=1
RELEASE_ID="$(api POST /releases -H 'Content-Type: application/json' -d "$REQ" | jget id)"
log "draft release $RELEASE_ID, uploading $ZIP_NAME"
ASSET_ID="$(api POST "/releases/$RELEASE_ID/assets?name=$ZIP_NAME" -F "attachment=@$ZIP" | jget id)"
ASSET_URL="$(api GET "/releases/$RELEASE_ID/assets/$ASSET_ID" | jget browser_download_url)"
log "downloading back $ASSET_URL"
curl -sSL --connect-timeout 30 --max-time 600 --fail-with-body -H "@$AUTH_H" -o "$REL/back.zip" "$ASSET_URL"
[ "$(sha "$REL/back.zip")" = "$ZIP_SHA" ] || die "downloaded asset sha256 differs"
unzip -tq "$REL/back.zip" >/dev/null || die "downloaded asset fails zip test"
SIG_ID="$(api POST "/releases/$RELEASE_ID/assets?name=$SIG_NAME" -F "attachment=@$REL/$SIG_NAME" | jget id)"
SIG_URL="$(api GET "/releases/$RELEASE_ID/assets/$SIG_ID" | jget browser_download_url)"
curl -sSL --connect-timeout 30 --max-time 600 --fail-with-body -H "@$AUTH_H" -o "$REL/back.sig" "$SIG_URL"
cmp -s "$REL/back.sig" "$REL/$SIG_NAME" || die "downloaded signature differs"

# publish at the built commit
REQ="$(python3 -I -c 'import json,sys;print(json.dumps({"draft":False,"target_commitish":sys.argv[1]}))' "$SRC_SHA")"
api PATCH "/releases/$RELEASE_ID" -H 'Content-Type: application/json' -d "$REQ" --output /dev/null -w '%{http_code}' > "$AUTH_DIR/publish"
PUBLISHED=1
TAG_SHA="$(api GET "/tags/$TAG" | jget commit.sha)"
[ "$TAG_SHA" = "$SRC_SHA" ] || die "published tag $TAG points at $TAG_SHA, expected $SRC_SHA"
for i in 1 2 3 4 5; do curl -fsSL --connect-timeout 30 --max-time 600 -o "$REL/anon.zip" "$ZIP_URL" && break; sleep 5; done
[ "$(sha "$REL/anon.zip")" = "$ZIP_SHA" ] || die "anonymous download of $ZIP_URL differs"
for i in 1 2 3 4 5; do curl -fsSL --connect-timeout 30 --max-time 600 -o "$REL/anon.sig" "$ZIP_URL.sig" && break; sleep 5; done
openssl pkeyutl -verify -rawin -pubin -inkey "$REL/sign.pub" -in "$REL/anon.zip" -sigfile "$REL/anon.sig" >/dev/null \
    || die "anonymous download of $ZIP_URL.sig does not verify"
log "published $TAG"

# update.json (and the fork-owned module.prop) in main
# A run that lost the race for main, or whose push went through but was
# reported failed, makes the commit again on the new tip of main. A failed fetch is tried again.
for try in 1 2 3 4 5; do
    if ! git_auth fetch -q origin main; then
        [ "$try" = 5 ] && die "fetch of main for update.json failed"
        log "fetch of main failed, trying again"; sleep 5; continue
    fi
    git checkout -q -B main FETCH_HEAD
    mkdir -p "$(dirname "$UPDATE_JSON_PATH")"
    python3 -I - "$UPDATE_JSON_PATH" "$VERSION" "$VC" "$ZIP_URL" "$CHANGELOG_URL" <<'PY'
import json, sys
path, version, vc, zip_url, changelog = sys.argv[1:]
with open(path, "w") as f:
    f.write(json.dumps({"version": version, "versionCode": int(vc), "zipUrl": zip_url, "changelog": changelog}, indent=2) + "\n")
PY
    git add -- "$UPDATE_JSON_PATH"
    if declare -F release_files >/dev/null; then
        RELEASE_FILES="" ZIP_SIZE="$(stat -c %s "$ZIP")"
        release_files
        for f in $RELEASE_FILES; do git add -- "$f"; done
    fi
    if [ -n "$SYNC_ROOT_PROP" ]; then
        sed -i -E "s|^version=.*|version=$(sedq "$VERSION")|; s|^versionCode=.*|versionCode=$VC|; s|^updateJson=.*|updateJson=$(sedq "$UPDATE_URL")|" "$SYNC_ROOT_PROP"
        git add -- "$SYNC_ROOT_PROP"
    fi
    if git diff --cached --quiet; then log "main already carries update.json for $VERSION"; break; fi
    git commit -q -m "update.json: $VERSION (versionCode $VC)"
    git_auth push -q origin HEAD:refs/heads/main && break
    [ "$try" = 5 ] && die "push of update.json failed"
    log "push of update.json failed, trying again on the tip of main"; sleep 5
done
got=""
for i in 1 2 3 4 5; do
    got="$(curl -fsS --connect-timeout 30 --max-time 600 "$UPDATE_URL" | jget versionCode || true)"
    [ "$got" = "$VC" ] && break; sleep 5
done
[ "$got" = "$VC" ] || die "$UPDATE_URL answers versionCode '$got', expected $VC"
# the forge's push mirrors: the tag push and the update.json push can reach a mirror out of order, and it
# rejects one (PushRejected) until its next sync. One sync request; the release is already live, so a
# failed request only logs a warning
api POST /push_mirrors-sync >/dev/null \
    || log "warning: the push mirror sync request failed: sync the mirrors by hand (POST /push_mirrors-sync)"
log "done: $UPDATE_URL -> $TAG"
