# Changelog

## v5.6

**Live Sync**
- A certificate added or removed while Live Sync was off, or in the first half minute after a boot, is synced as soon as Live Sync starts. Before, it waited for the next change, a Force Sync or a reboot, and a removed certificate stayed trusted until then.

**Module**
- The empty file Android leaves behind when it removes one of two certificates with the same subject is no longer counted or listed as a certificate, and never replaces a stock certificate of that name.
- A certificate named `<hash>.1` with no `<hash>.0` in the store is shown with a wrong file name and the name it needs, instead of as trusted: Android never finds it.
- A changed certificate of the same size is copied also when another file with a blank in its name ends in the same name.
- Android 14+: `system_server` can no longer miss the certificates when it starts at the very moment of the boot inject. Before, it kept the stock store until the next restart while the log could say "Verify OK".
- Android 14+: every sync and Force Inject checks that zygote and `system_server` see the overlay and mounts it where it is missing, without a rebuild.
- `service.sh` started with a relative path is recognised by the locks and the watcher check.

**Interface**
- Log level 0 writes errors only; the `===` section lines are left out as well.
- A new log level also applies to a running Live Sync. Before, it kept the old one until it was restarted.
- The certificate cards update by themselves while the WebUI is open, and the status follows a sync within a few seconds.
- With Live Sync off, the page says that changes wait for Force Sync or a reboot. Before, it named only the reboot.
- A long serial number or name wraps inside its certificate card. Before, a long name hid tags such as "wrong file name".

**Tests**
- Behaviour tests for all of the above.

### Fork build after v5.5-ci31
- Includes v5.6 from upstream (its list is under v5.6 in CHANGELOG.md).
- If the phone was soft-restarted from the root manager with an earlier version of this module, restart it fully once after this update: a second Live Sync process left behind by a soft restart ends only then.
- Android 14+: where a sync or Force Inject mounts a missing overlay, it mounts it over `/system/etc/security/cacerts` as well, like the boot inject of this fork.
- The Action button's lists leave out the empty file Android leaves behind for a removed certificate, and give the number a certificate name needs (`<hash>.0`, `<hash>.1`) where one is missing before it.
- At log level 0 a failed manual sync still writes its `===` line before its first error, so the Action button can show the errors of that sync. A sync without an error writes nothing.
- Live Sync tries a sync again at its next check when another sync or a Force Inject held the lock for too long. Before, that sync was dropped, and a removed certificate could stay trusted.
- Help page and README say what the module does now: the Action button syncs first and then shows the status, Force Sync works with Live Sync off, and an install or update resets the fail counter.
- A certificate in binary (DER) form that holds the text of another certificate in one of its fields is stored, named and shown as itself. Before, the inner one went into the trust store in its place. It is stored as PEM on every Android version, so Flutter apps do not read the inner one either.
- Of a custom file in DER form with a private key behind the certificate only the certificate goes into the trust store, which every app can read.
- A very large user certificate no longer holds up the boot inject or a sync. Before, it could take minutes or longer, and a certificate removed meanwhile stayed trusted.
- A process of an app is never taken for a running sync or for Live Sync, whatever it calls itself. Before, an app could stop every sync that way.
- An app that keeps starting processes named `zygote` can no longer make the inject count as failed.
- The WebUI shows the certificate of a PEM file that is really stored, and a certificate with a very long name as what it is.
- Of a PEM file only its first certificate goes into the trust store. Further certificates, text around it and a private key in the file stay out, and the log warns about them.
- Only a whole certificate is stored and counted as trusted. An empty file, a saved web page, a `.p12` or a file cut short is left out, and a user certificate of the same name stays.
- "Trusted" now means that this very certificate is in the store, not another one under the same file name.
- After a failed sync or inject the status says FAILED instead of WORKING or READY, until one succeeds. After an update the status stays right until the reboot.
- A failed sync is tried again at the next check of Live Sync.
- Android 13 and older: a soft restart with Live Sync off, or a Force Inject after a failed refresh, no longer leaves a removed certificate trusted.
- Android 13 and older: where KernelSU is loaded late, with Android already running, the certificates are injected too.
- Android 14+: an app or `system_server` that starts while the store is rebuilt no longer keeps the old certificates.
- An inject that cannot finish no longer leaves the phone with a partly filled store or without one.
- Live Sync: one watcher at any time, also after a soft restart. Turning it off waits for a running sync instead of ending it half way, and works also while a watcher is starting.
- Live Sync watches a custom certificate folder again that was deleted or renamed and made again.
- A full `/data` no longer blocks every sync until a restart and no longer lets two syncs run at once; the log and the Action button name it as the reason.
- A certificate replaced by another one of the same size and time is noticed.
- An `exclude_subjects` rule that takes out one certificate no longer hides another CA with the same subject.
- Bootloop guard: a phone that needs more than 3 minutes to boot (up to 30), or runs the boot scripts twice, is no longer counted as a failed boot, and the raised counter is on the disk before the inject starts.
- Force Inject and Force Sync from a terminal app's root shell work for the whole phone. Where that is not possible they change nothing and say so.
- The advice on a wrong file name gives a name that is free and that Android reads.
- The installer stops when the module was not unpacked completely, and writes the default rules again into rule files a full disk left empty. To keep a rule file without rules, leave a line with `#` in it.
- Removing the module also takes away an overlay that is in use.
- WebUI: switches no longer jump back on a late status answer, a failed command is shown as an error and not as an empty list, and a certificate that expired today is shown as expired.

## v5.5

**Module**
- Android 14+: the boot finds zygote by its command line, like the inject, so the deferred inject no longer waits out the 60 s zygote timeout where zygote64's process name is `main`.
- Installing an update or removing the module unmounts a leftover `/mnt/tuc_stage` before removing it, instead of deleting the files inside it, which can be the ones the trust store shows.
- A failed inject releases the staging mount in every namespace it reached.
- A removed user certificate that had the file name and size of a stock certificate no longer stays in the trust store: the next sync puts the stock certificate back.
- An `exclude_subjects` rule that drops a user certificate saved under a stock certificate's file name keeps that stock certificate in the trust store (also with no stock snapshot); `--status`, `--certs` and the WebUI show the user certificate as excluded.
- A custom certificate with the file name of a user certificate stays in the trust store when an `exclude_subjects` rule matches only the user certificate.
- The last rule in `exclude_hashes` or `exclude_subjects` also applies when the file has no final newline.
- A line of only spaces or tabs in `exclude_subjects` is ignored like an empty line. Before, it matched every certificate.
- Only regular files in Android's user certificate folder are staged. Before, a link there was followed, so the file it pointed at was copied into the trust store.
- Where `mount` refuses the tmpfs mode option, the plain tmpfs is set to 0755 before any certificate is copied into it; one that cannot be set, or already holds a file, is unmounted and nothing is injected.
- Removing the module no longer deletes the files in the pre-v3 `/data/local/tmp/cert`; only an empty one is removed.

**Live Sync**
- Two Live Sync starts at the same moment no longer both run a watcher.
- Turning Live Sync off while a watcher is starting waits for the start, or reports a failure and changes nothing.
- Turning Live Sync off when the watcher does not stop within about 4 s also ends the processes it started.
- A starting watcher that clears a dead sync's lock no longer also deletes the lock of a sync that took it right after.

**Interface**
- New Action button in the root manager (Magisk v28+, KernelSU, APatch), from `action.sh`: it shows the status, names each certificate with a wrong file name and the name Android needs, and runs one sync. It never lifts the bootloop guard.
- `service.sh --help` (or `-h`) lists every command; an unknown command prints the same list before `rc=1`.
- The WebUI labels log level 0 "errors only" instead of "off".
- The README, the help page and the blocked-boot log line give `service.sh --reset-fail` as the way to lift the bootloop guard; setting `boot_fail_count` to 0 by hand lifts it only at the next boot.

**Tests**
- Behaviour tests for the Action button, the command line, Live Sync events and watcher stop, rule files, the user certificate folder, uninstall and the staging fixes.

### Fork build (Forgejo)
- The boot log at log level 2 also names awk, md5sum and od, which the certificate name checks and the fast store fill need.
- The Action button prints the first errors a failed sync logged, so the cause shows without the WebUI; the log path follows.
- A sync skipped because another one was still running shows that reason under "Sync failed" on the Action button; `service.sh --sync` reports such a skip as `busy=1`. Before, the Action button gave no reason.
- `service.sh --config` with an unknown key or a value it does not take prints why, with the allowed keys or values, before `rc=1`. Before, it printed only `rc=1`. Typed text in that line shows anything but letters, digits, `.`, `_` and `-` as `?`.
- While the bootloop guard is active, the Action button prints the command that lifts it (`sh /data/adb/modules/trust-user-certs/service.sh --reset-fail`), since plain Magisk has no WebUI with Reset Fail Counter.
- A custom certificate whose file name holds a space no longer makes every sync fail. The faster store fill of v5.5 split such a name in two, so the sync stopped before its deletion pass and a user certificate removed in Android settings stayed in the trust store.
- The size check after each copy falls back to checking file by file when awk fails or `wc` cannot read a certificate. Before, a user certificate that could not be read was left out of the new set without an error, so the sync removed it from the trust store, and a cut copy passed the check when awk failed.
- A certificate whose copy into the trust store is cut short, for example by a read error, no longer leaves the cut file there: the previous file of that name, such as the stock certificate or the older version, is written back, and the sync reports the failure.
- A sync compares every certificate again when md5sum cannot read one of them. Before, a changed certificate of the same size that md5sum skipped kept its old copy in the trust store.
- Releases no longer merge upstream changes on their own: a release stops when upstream has commits that are not in the fork yet, so only upstream code merged (and reviewed) in the fork is released.
- Each release page links the changelog and lists the commits since the previous release.
- Releases add a detached Ed25519 signature (`<zip>.sig`) next to the zip; `release-signing.pub` in the repository verifies it (README, Installation). A release without its signing key stops before anything is published.
- The Action button no longer shows errors of a Live Sync pass that ran at the same moment as the errors of its failed sync. The log now writes the "Manual sync" line once the sync has its turn, and a failed sync, also one of the watcher, ends with the error line `Live sync failed (rc=N)` (a successful one still logs `Live sync finished (rc=0)`); the button prints only the errors between the two.
- The trust store's SELinux label and the owner of `cacerts-added` are read without `awk` on the PATH. Before, where only busybox had awk, the default label replaced the store's own one, and without `stat` a root-owned `cacerts-added` was not given back to system.

### Fork build after v5.5-ci27
- Release pipeline hardening (720107e): code that runs during the build step can no longer write the runner's `GITHUB_ENV` and `GITHUB_PATH` files, which the runner applies to the release step that holds the release token and the signing key. The build stops when one of them changed. The module's files are unchanged in this release.

### Fork build after v5.5-ci28
- The Action button runs its sync first and then shows the status, so one press reports the state that sync left. Before, it showed the status read before the sync (the order since the button came in), so a press that put a new certificate into the trust store still said PARTIAL until the next press.
- When the status is PARTIAL, the Action button names each user or custom certificate that is not in the trust store, under "Not in the trust store". Before, it gave only the count.
- Android 14+: the merged certificate set is also bind mounted over `/system/etc/security/cacerts` (the same tmpfs as the APEX store, in the same namespaces), so apps whose own TLS library reads that path, such as Flutter apps, trust user and custom certificates too. A bind that fails there is logged as a warning; the APEX store alone decides whether the inject is verified. Android 13 and below are unchanged.
- Android 14+: a user or custom certificate in DER form (as Android saves the ones installed in Settings) goes into the trust store as PEM, which the TLS library of Flutter apps needs. The PEM is checked by decoding it again; a conversion that does not match fails the sync, and the trust store is left as it is. Status, the certificate list and the exclusion rules count the PEM copy as the same certificate. Without a `base64` tool the DER file is stored as before.

### Fork build after v5.5-ci29
- The Action button prints certificate file names, and `service.sh` an unknown command, as they are. Before, under mksh (Android's shell) or dash a backslash in them was read as an escape: a custom certificate named `a\cb.pem` showed as `ab.pem` or `a`, and the line ran into the next one.

### Fork build after v5.5-ci30
- The Action button lists each user or custom certificate an exclusion rule keeps out of the trust store, under "Excluded by rule". Before, it gave only the count. It counts them the way `service.sh --status` does.
- The Action button's certificate lists give each certificate's common name (CN) after its file name, for example `user 87bc3517.0 (Example Root CA)`, so a certificate can be told apart without the WebUI. A byte of the name outside printable ASCII shows as `?`. A certificate without a CN, or a device without `od` or `awk` (or `base64`, for a PEM file), gets the file name alone, as before.
- The service log names each certificate an exclusion rule keeps out at the normal log level (`Excluded by hash: <hash>`, `Excluded by subject '<pattern>': <file>`), once per sync or inject. Before, only the verbose level logged it. `--status` and `--certs` log nothing of it.
- The log path the Action button prints under "Sync failed" is the module's own log setting (`LOG_FILE` in `sh/common.sh`), not a second copy of the path written into `action.sh`. On a device the path is the same as before.
- Each release page gives the `openssl pkeyutl -verify` command that checks the zip's `.sig` with `release-signing.pub`, with that release's file names, below the versionCode, sha256 and updateJson lines.

## v5.4

**Module**
- The bootloop guard stays active after a blocked boot until Reset Fail Counter or Force Inject lifts it; Live Sync and polling do not inject meanwhile. Reset Fail Counter reports a failure when the guard stays active, and the WebUI shows it as an error.
- Certificates in `/data/local/tmp/cert` are no longer imported at install or boot; a warning is logged instead.
- A short, empty or truncated certificate copy never replaces the live trust store. On Android 14+ the new set is built before the old overlay is released.
- Force Inject waits up to 20 s for a running Live Sync instead of running at the same time, and the deferred inject at boot on Android 14+ takes the same lock (it still injects if the lock stays busy).
- The temporary trust store mounts are created with mode 0755.
- `exclude_hashes` lines other than eight lowercase hex digits are ignored.
- `--status`, `--certs` and the WebUI count a certificate as excluded only when it is not in the store and a rule matches it; one added since the last sync shows as not trusted. `STAGE_CERTS` is empty while a sync runs.
- Poll mode no longer misses a change made during a sync.
- On Android 14+ a Live Sync gives the certificates it adds the trust store's own SELinux label.
- An empty certificate directory no longer gets a stray file named `*`.
- The boot fail counter, stats and config are written via a temporary file, so a failed write keeps the old value.
- Android 14+: Force Inject after a blocked boot (and any other full inject while the phone is running) now reaches the apps. Before, it missed zygote64 on ROMs where its process name is `main` (HyperOS), so apps kept the stock store while the log said "Verify OK". This was already wrong in v5.3.
- Android 14+: verification also checks that zygote sees the overlay, so a miss shows as a failure and Force Inject repairs it. Apps already running get the certificates as well.
- The temporary `/mnt/tuc_stage` mount no longer stays behind after an inject.
- Force Sync while the bootloop guard is active says "Sync skipped - the bootloop guard is active" instead of "Sync failed".

## v5.3

**WebUI**
- The JustTrustMePro and GitHub links open in your browser instead of inside the WebUI, where a website could reach the root manager.
- Help: every command sits in a box with a COPY button, tables read well on a phone, and a back-to-top arrow shows once you scroll down.
- Help: the contents and the links to other sections no longer add steps to the phone's Back. One Back leaves the help page, however many sections you opened.

## v5.2

**WebUI**
- Certificates in PEM format (text, e.g. an export from HttpCanary) are now shown with their name, issuer, dates and serial. Before, their card only said "could not be parsed as DER", although Android trusted them.
- Every card shows the file format (PEM or DER).
- A certificate whose file name Android cannot use is tagged "wrong file name" and shows the name it needs (e.g. `87bc3517.0`). Before, it showed as trusted although Android ignores it. You no longer need openssl to find the right name.
- Such a certificate no longer counts as trusted: the status shows PARTIAL with "1 cert has a wrong file name". The same goes for `--status` on the command line.
- With more than 40 user certificates the custom ones are still listed, and the list says how many were left out.

**Module**
- The log warning for a wrongly named custom certificate gives the right file name, and also catches a name that only looks right (e.g. `12345678.0` for a certificate that needs `87bc3517.0`).
- Exclusion rules by name (`exclude_subjects`) now also work for PEM certificates.
- Exclusion rule files saved on Windows (CRLF line endings) work.
- The installer shows the real version instead of "v4".

**Fork (Forgejo builds)**
- The bootloop guard stays active after a blocked boot until Reset Fail Counter or Force Inject lifts it; Live Sync and polling do not inject meanwhile. Reset Fail Counter reports a failure when the guard stays active, and the WebUI shows it as an error.
- Certificates in `/data/local/tmp/cert` are no longer imported at install or boot; a warning is logged instead.
- A short, empty or truncated certificate copy never replaces the live trust store. On Android 14+ the new set is built before the old overlay is released.
- Force Inject waits up to 20 s for a running Live Sync instead of running at the same time, and the deferred inject at boot on Android 14+ takes the same lock (it still injects if the lock stays busy).
- The temporary trust store mounts are created with mode 0755.
- `exclude_hashes` lines other than eight lowercase hex digits are ignored.
- `--status`, `--certs` and the WebUI count a certificate as excluded only when it is not in the store and a rule matches it; one added since the last sync shows as not trusted. `STAGE_CERTS` is empty while a sync runs.
- An empty certificate directory no longer gets a stray file named `*`.
- The boot fail counter, stats and config are written via a temporary file, so a failed write keeps the old value.
- Module updates come from this fork's releases on Forgejo.

---

## v5.1

**WebUI**
- Opens fast again on a quick reopen: no more waiting about 3 seconds and then a slow mode that froze the page on every refresh. Status shows in about a second.
- The log updates on its own every few seconds while the WebUI is open, and keeps your place when you scroll up to read older lines.
- Changing the log level shows in the log right away; choosing verbose also turns on the DBG filter.

---

## v5

**Module**
- New card banner in the root manager (SukiSU-Ultra and other managers that support module banners).

No functional changes - user CA certificates are moved into the system trust store exactly as in v4. Updating is optional.

---

## v4

Live Sync rewritten on busybox `inotifyd`, the bundled binary is gone, and the
module no longer breaks installing the first user certificate. Custom
certificates are watched and verified. New built-in help page.

### Fixed - Live Sync did not work without Termux

- **The bundled `bin/inotifywait` could not run on most devices.** It was built
  in Termux and dynamically linked against `libinotifytools.so` with a Termux
  `RUNPATH`, so it only started where Termux with `inotify-tools` was installed
  - and even there only after the first unlock, because `/data/data` is
  credential-encrypted. Everywhere else the linker failed on every call:
  `CANNOT LINK EXECUTABLE … libinotifytools.so not found`.
- **The failure was accepted and retried forever.** `detect_inotify()` only
  rejected exit codes ≥ 126, but a linker failure exits with 1. The watcher then
  retried every 5 s from boot, logged at debug level only, never fell back to
  polling, while the UI showed "event-driven". Live Sync silently did nothing.

### Changed - Live Sync

- The binary is removed. Live Sync now uses the root manager's own busybox
  `inotifyd` (Magisk, KernelSU, SukiSU and APatch all ship it) writing into a
  FIFO that the watcher reads with the shell's builtin `read`. Idle cost: two
  sleeping processes, nothing spawned.
- Watches `cacerts-added`, its parent `/data/misc/user/0` (so the first
  certificate ever is seen even when the directory does not exist yet) and the
  custom certificate directory. Only creations, completed writes, deletions
  and renames count - reading certificates never triggers a sync.
- **One sync per change.** Events are debounced (2 s of quiet, at most 10 s),
  measured on HyperOS 3: install = create + write, remove = write + delete.
- **Self-healing.** A health check every 60 s restarts a dead `inotifyd` and
  resyncs; more than 5 failures in 10 min, or no `inotifyd` at all, switches to
  polling every 30 s (`stat` fingerprint instead of `ls -la`). Detection tests
  the real thing - the watcher is started and must stay alive.
- **Process identity.** A PID from a file counts only if the process is alive,
  not a zombie, and its command line contains the module's path. Stale runtime
  files are cleared at boot. Previously any process named `service.sh` - e.g.
  another module's - with a recycled PID made the watcher refuse to start.
- Clean shutdown in ~0.2 s (traps before the PID file, 0.2 s polling), one log
  line per stop; `--watch-stop` and `uninstall.sh` only signal verified PIDs.
- A watcher started from the UI always runs under busybox ash, like at boot.
- The installer no longer kills the running watcher by an unverified PID; the
  old one keeps working until the reboot that activates the update.
- `--status` adds `WATCH_MODE=events|poll`, `INOTIFYD_PID`, `INOTIFYD`,
  `WATCH_RESTARTS`, `CUSTOM_TRUSTED`, `CUSTOM_EXCLUDED`.

### Fixed - the first user certificate could not be installed

- `post-fs-data.sh`, the installer and the watcher created
  `/data/misc/user/0/cacerts-added` as `root:root`. On a device without user
  certificates Android (KeyChain runs as uid system) then could not write into
  it. The module no longer creates it; Android does, with the right owner.
- Repair on install and at boot: a root-owned empty `cacerts-added` is removed,
  a root-owned one with files is handed to `system:system 0755`. A directory
  owned by system is never touched.

### Fixed - custom certificates were never verified

- `verify_inject` only checked user certificates, so a custom certificate that
  never reached the store still reported `Verify OK`. Custom certificates are
  now checked the same way:
  `Verify OK - 151 certs live, 1/1 user certs trusted, 1/1 custom certs trusted`.
- The WebUI shows `PARTIAL` when a custom certificate is missing and a
  `custom x/y` chip when you have any.

### Added

- **Help page** (`HELP` in the WebUI): what the module does, installing
  certificates and the three Settings options, custom certificates, injection,
  Live Sync, boot-loop guard, exclusion rules, CLI, troubleshooting, file
  layout. Includes the Xiaomi.eu / HyperOS 3 menu path.
- Live Sync on the custom certificate directory - no more Force Inject after
  dropping a file there.

### Unchanged

The injection itself (staging, mounts, `nsenter`), the boot-loop guard and its
fail-counter semantics are untouched; `post-fs-data.sh` only lost the `mkdir`.

### Testing

Tested on a Poco F6 Pro, Xiaomi.eu ROM (HyperOS 3, Android 16), SukiSU-Ultra:
install/remove through Settings, custom certificates, `inotifyd` restart,
stop/start, WebUI toggle. A sandbox harness with 145 checks covers the watcher,
fallbacks, process identity, boot flow, ownership repair and verification.

---

## v3.1

### Fixed - the Live Sync watcher could die with the manager app

A watcher started from the WebUI (the Live Sync toggle) was a child of the
manager app's root shell, so it inherited the app's cgroup. When Android froze
or killed the manager, the watcher went with it and the UI showed `DEAD` until
the next reboot. A watcher started at boot was unaffected, so this only bit
people who used the toggle.

- `run_watcher` now calls `daemon_detach()` first: it moves itself into the root
  cgroup (`cpuctl`, `cpuset`, `stune`, `blkio`, `memcg`, unified
  `cgroup.procs`) and sets `oom_score_adj` to -1000, so a UI-started watcher
  behaves like a boot-started service.
- **Force Sync** restarts the watcher when Live Sync is enabled but the process
  is gone, and reports `watcher=restarted`.
- The runtime line now points at Force Sync instead of telling you to toggle
  Live Sync off and on.
  
---

## v3

### Fixed - critical

- **`local` outside a function killed `post-fs-data.sh` on Android 7–13.**
  `local selinux_ctx` sat in the body of an `if` block. In dash/busybox-ash that
  aborts the script, so the tmpfs was never mounted and no certificate was ever
  injected - while the boot fail counter had already been incremented, so the
  module disabled itself after three boots. Never noticed on Android 14+, which
  takes the other branch.
- **`LIVE_SYNC=0` disabled the whole module on Android 14+.** The early
  `exit 0` for a disabled Live Sync ran *before* the deferred injection block.
  The deferred inject now runs first, unconditionally.
- **Injection success was never verified.** `inject_high()` ignored the result of
  every `mount` call and always returned 0, so a completely failed inject was
  reported as "complete" and reset the bootloop counter. There is now a real
  verification step (`INJECT_OK` in the stats file) that checks the live store
  against the staged set and confirms every user certificate is present.
- **The WebUI reported NOT WORKING on Android ≤ 13.** Status counted only
  `/apex/com.android.conscrypt/cacerts`, which does not exist before Android 14.
  Status now comes from a single `service.sh --status` call that knows which
  store the running Android version actually uses.
- **Most WebUI buttons did nothing.** The UI assumed the single-argument
  `ksu.exec(cmd)` bridge. KernelSU/SukiSU/APatch expose a callback form
  (`ksu.exec(cmd, options, callbackName)`), and where the legacy form is absent
  the calls silently failed. The bridge is now probed at startup and both shapes
  are supported, with a visible error screen if neither works.

### Fixed - security

- **XSS in the certificate list.** `cert.cn` / `cert.o` were injected into
  `innerHTML` unescaped. Since the WebUI holds root through `ksu.exec`, a
  certificate with a crafted CN meant arbitrary code execution as root.
  All interpolated values are escaped now.
- **Custom certificate drop-in moved out of `/data/local/tmp/cert`.** That path
  is writable by the `shell` user, so anyone with adb could install a
  *system-trusted* CA. It is now `/data/adb/trust-user-certs/certs`, mode 0700.
  Existing certificates are migrated automatically on install and on boot.

### Fixed - correctness

- Bootloop counter is reset only after `sys.boot_completed` plus a settle delay,
  instead of immediately after mounting - v2's guard could never trigger.
- Certificate **removal** now propagates. The stage is rebuilt from a pristine
  snapshot of the OS trust store, so deleting a user certificate removes it from
  the system store on the next sync.
- Repeated injects no longer stack mount points; the previous overlay is torn
  down in the global namespace and in the zygote/init namespaces first.
- The sync lock now guards the operation that actually writes, is stored with a
  PID, and stale locks are cleared automatically instead of disabling Live Sync
  until the next reboot.
- All stats writes go through a lock, so the watcher and a UI-triggered sync can
  no longer clobber each other's file.
- `copy_custom_certs()` no longer writes into the watched directory, which used
  to retrigger the watcher on every inject.
- `pgrep zygote` already matches `zygote64`; the duplicate call was removed.
- Custom certificates not named `<subject_hash_old>.0` now produce a warning
  instead of being silently ignored by Android.
- SDK detection can no longer end up empty and break every numeric comparison.

### Removed (dead code)

- `MODULE_APEX_CONSCRYPT_DIR`, `MODULE_SYSTEM_CERT_DIR` - defined, never used.
- `log_warn()` - defined, never called (it is used throughout now).
- `LAST_LIVESYNC_HEARTBEAT` - written every 45 s, never read by anything.
- `$MODPATH/apex/...` staging directory - Magisk never mounts `/apex`.
- `$MODPATH/system/etc/security/cacerts` - empty, unused.

### Added - no unchecked external dependencies

Nothing outside the shell is assumed to exist any more. `sh/common.sh` resolves
every risky tool once at load time, in this order: the command on `PATH`, then
the same applet from busybox (Magisk, KernelSU/SukiSU, APatch, busybox-ndk or
`/system/bin`), then a pure-shell implementation where one is possible.

| Tool | Fallback |
|---|---|
| `nsenter` | busybox; otherwise the namespace binds are skipped and a warning explains the consequence |
| `pgrep` | busybox; otherwise `list_pids_by_name()` walks `/proc/*/comm` |
| `pkill -P` | busybox; otherwise `kill_children()` parses `/proc/*/stat` |
| `setsid` | `nohup`; otherwise a plain background job with every fd redirected (`spawn_detached()`) |
| `stat -c %s` | busybox; otherwise `wc -c` (`file_size()`) |
| `base64` | busybox; the WebUI asks `service.sh --b64cmd` at startup and pipes through whatever came back |
| `md5sum` | dependency removed - the poll watcher compares the directory listing directly |
| `find` | dependency removed - the versioned APEX directory is located with a glob |

The resolved toolchain is logged once per boot (`log_tools`) and reported by
`service.sh --status` as `BUSYBOX`, `TOOL_NSENTER`, `TOOL_PGREP`, `TOOL_SETSID`,
so a device missing something shows it in the log instead of failing silently.

### Changed

- `inotifywait` moved from `system/bin/` to the module's own `bin/`, so it is no
  longer mounted into `/system/bin` for every app on the device.
- Log lines carry timestamps and the log rotates at 256 KB (keeping the last
  300 lines).
- Runtime state moved out of the module directory into `/data/adb/trust-user-certs`.
- Configuration survives module updates instead of being reset every install.
- Exclusion rules are configurable: `exclude_hashes` and `exclude_subjects`.
- `service.sh` gained a command interface: `--status`, `--certs`, `--log`,
  `--clear-log`, `--force-inject`, `--sync`, `--watch-start`, `--watch-stop`,
  `--config KEY VALUE`, `--reset-fail`.
- WebUI: working Live Sync toggle, one root call per refresh instead of ~10,
  per-certificate source/trust badges, and PARTIAL / BLOCKED states.

---

## v2

ReBuild

---

## v1.0.0 - 2026-06-27

Initial release.

### Core
- Android 13 and below: tmpfs inject over `/system/etc/security/cacerts` at `post-fs-data`
- Android 14+: deferred bind mount injection into APEX Conscrypt at `service.sh` stage, after zygote is ready
- Per-process namespace injection into init, zygote, zygote64
- Bootloop protection via fail counter (stops after 3 failed boot attempts)
- AdGuard compatibility - conflicting intermediate certificates are automatically removed
- Custom certificate support via `/data/local/tmp/cert/`

### Live Sync
- Background `inotifywait` watcher on `/data/misc/user/0/cacerts-added`
- Automatic fallback to 30s polling if `inotifywait` is not available
- Sync lockfile prevents self-triggering when sync writes to watched directory
- 1-second debounce collapses rapid event bursts into a single sync
- Atomic stats file writes (PID + status + heartbeat in one `mv`) prevent race conditions with UI reads

### WebUI
- Module status with cert counts and fail counter
- User certificates section - lists installed CA certs with CN, organization, valid from, valid until, serial number; parsed from DER format in pure JavaScript (no external binaries)
- Live Sync status using `/proc/<pid>` liveness check - immune to Android Doze/suspend false-dead readings
- Log level control (off / normal / verbose)
- Actions: Force Inject, Force Sync, Reset Fail Counter
- Service log with INFO / WARN / ERR / DBG filters
