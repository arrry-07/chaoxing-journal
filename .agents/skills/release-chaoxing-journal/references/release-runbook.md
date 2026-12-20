# Release Runbook

Read only the phases required by the current release stage. Re-open current
repository files and scripts before copying a command or version.

## 1. Establish the release baseline

- Read root `AGENTS.md`, `docs/ai-workflow/PROJECT_STATE.md`,
  `docs/guides/开发与贡献.md`, the update guide, the current plan, and the last
  matching release review.
- Check `git branch --show-current`, `git rev-parse HEAD`,
  `git status --short --branch`, and `git diff --name-only`.
- Identify unrelated modified and untracked files. Keep them out of the release
  branch, staging area, and documentation unless the current task explicitly
  includes them.
- If the implementation is not yet isolated, create a release branch from the
  intended base. Because `main` enforces PR + required CI with zero bypass,
  never push directly to `main` and never add `[skip ci]` to a PR targeting
  `main`.
- Create the release ledger from `SKILL.md`. Update it at phase boundaries, not
  after every shell command.
- **Stage 2 pre-flight checklist**: before editing version files, verify remote
  Tag/Release and device `versionCode` occupancy, confirm local `GITEE_TOKEN`
  availability with `with-secret list` (never echo secrets) and website backup workflow authorization,
  check whether `origin/main` is already an ancestor of reviewed `dev` (if so,
  freeze directly into a single `dev -> main` PR rather than two back-to-back PRs),
  and verify target Orca devices are ready.

## 2. Freeze the candidate

- Confirm the included fixes and tests before editing version metadata.
- Search source and remote state for the proposed version and build code:
  `pubspec.yaml`, `AppVersion`, docs, local Tags, GitHub Releases, Gitee
  Releases, and the latest public manifest.
- Update all of: Android version declaration, `AppVersion`, `CHANGELOG.md`,
  `README.md`, installation guide, and release notes.
- Run the metadata and changed-format checks. Record the frozen commit.
- Keep the recorded candidate source stable. A later change requires another
  input review: invalidate affected tests and the APK when build inputs change,
  not every unrelated result.

## 3. Verification matrix

Scale checks using the current repository `docs/ai-workflow/VALIDATION.md`
when present. For a formal release, cover the normal matrix on final integrated
inputs, using applicable original logs and required CI rather than duplicating
the full local matrix at each phase:

- Focused tests for every changed behavior and failure boundary.
- Release metadata, full changed-Dart format, and `dart analyze` /
  `flutter analyze --no-pub`.
- One full Flutter suite; benchmark flags follow current tests and acceptance
  requirements, not an old command snapshot.
- Shanghai and Los Angeles time-zone tests.
- Native checks, Gradle unit tests, instrumented-test compilation, and lint.
- PowerShell manifest tests, Python Gitee synchronizer tests, workflow contract
  tests, and `actionlint` when update distribution changed.
- CI on the final PR head, merged main, and Tag when a formal release exists.

Use `verified-delivery`'s `delivery.py` to reuse evidence only when its recorded
input fingerprint and environment still match. On Windows Chinese-path build
failures, use a clean ASCII export, verify every tracked input by hash, and do
not reuse old `build/` output.

## 4. Build and inspect the APK

- Export the frozen commit to a clean directory. Use the normal entry point,
  locked dependencies, SDK 36/build-tools 36, JDK 17, and the original signing
  material outside the repository.
- Build a two-ABI Release: `arm64-v8a` and `x86_64`.
- Inject the project's Supabase publishable key for formal APKs and feedback
  integration previews. Follow the build command in
  [开发与贡献](../../../../docs/guides/开发与贡献.md#安装身份与发布).
- Inspect the actual APK, not build logs:
  package `com.example.studyassistant.journal`; canonical version/build code;
  minSdk 26; targetSdk 36; expected Flutter engine ABI; no debugger flag;
  Android Signature Scheme v2 with the established experience certificate;
  ZIP CRC; 16 KiB alignment; exact byte size and SHA-256.
- Name the artifact `chaoxing-journal-VERSION.apk`; generate
  `SHA256SUMS.txt`. Keep candidate and final-main artifacts separate.
- Use `python scripts/verify_apk_and_report.py <apk> --expected-version <X.Y.Z+CODE>` to avoid
  hand-rolled binary inspection.

## 5. Device roles and acceptance

<a id="device-roles"></a>

### Device roles (verified 2026-12-02; Orca CLI updated 2026-12-10)

`orca emulator devices` labels (`physical`, model name) and adb serials are discovery
hints, not identity. Confirm the role before every install.

| Role | Confirm by | Use for | Never |
| --- | --- | --- | --- |
| MuMu `学习通` instance (primary acceptance) | MuMu Manager instance named `学习通` (`D:/mumu/nx_main/MuMuManager.exe info -v all`, index=2); installed app `firstInstallTime` = `2026-11-04 19:05:10`, adb `127.0.0.1:16448`. (Historical serials such as `emulator-5558` or misreported `physical` labels may point to the same instance.) | Daily previews, Stage 1/2 original-signature data-preserving acceptance, screenshots, the single concentrated live-account refresh. | Uninstall, clear data, instrumentation, `--allow-wipe-physical`. |
| Huawei CDY-AN00 (physical) | adb serial `MKB4C20605047402`, Android 10; installed app `firstInstallTime` = `2026-11-11 22:53:16`. | Maintainer standing authorization (2026-12-02): use proactively when connected, without asking each time, for data-preserving `install -r` acceptance, OEM notification/background/permission behavior, and real-device visual checks. | Same as MuMu; repeated live-account refreshes (`9010`). |
| Isolated emulators `cx-journal-iso35` + `cx-journal-fb015-peer35` | Paired Android 35 AVD names in `orca emulator devices` / Android SDK AVD list (host-pipe controlled, not booted by default). | Dual-device sync and ALL dual-device offline / airplane-mode / Wi-Fi-off scenarios use the paired AVDs; single-device instrumentation, destructive resets, or fresh-install/migration paths may use a single isolated AVD (such as `cx-journal-iso35`). Never disconnect network on MuMu TCP instances. | Data that must persist. |

1. Run `orca emulator devices --json` and `adb devices -l`. Do not select a device by a
   historical serial or by an emulator/physical display label.
2. Read `dumpsys package com.example.studyassistant.journal` on the candidate.
   Proceed only when `firstInstallTime` (and the serial, for Huawei) matches the
   table; when MuMu serials are ambiguous, check
   `D:/mumu/nx_main/MuMuManager.exe info -v all` for the started `学习通`
   instance and its adb port.
3. On mismatch, stop and report. A changed `firstInstallTime` means the app was
   reinstalled and data was lost; treat it as a P0 finding.
4. `scripts/run_android_tests.py` refuses both data-preserving devices by
   serial and `firstInstallTime`. Update `PROTECTED_*` there and this table
   together when a role changes.

### Acceptance

- Before install, record `dumpsys package` `versionCode`, `versionName`,
  `firstInstallTime`, and `lastUpdateTime`.
- Pre-check devices via `orca emulator devices --json` / `orca emulator attach` while final `main` CI is
  running (and prompt screen unlock if Huawei is locked) so device readiness is
  confirmed before the APK build finishes.
- Install with `adb install -r`; never uninstall or clear app data.
- Verify preserved `firstInstallTime`, login state, course/assignment data,
  MainActivity launch, changed behavior, and the relevant failure path.
- Pull or inspect the installed `base.apk` and compare its SHA-256 with the
  tested artifact.
- Capture only the screenshots needed to prove untestable or visual behavior
  (`adb -s <serial> exec-out screencap -p > <out.png>`).
- Release Orca device helper processes immediately once acceptance finishes or before
  switching threads: run `orca emulator kill` on data-preserving MuMu
  and Huawei devices (then gracefully stop MuMu via `MuMuManager.exe control -v <index> shutdown` when finished), and `orca emulator shutdown` on temporary isolated AVDs.
- MuMu alone satisfies ordinary acceptance. When the Huawei device is
  connected, prefer adding it for login/Cookie, notification, background,
  Kotlin/Manifest, or layout changes; it is stronger evidence. Disclose a
  skipped real-device run as a gap; it does not block by itself.

## 6. GitHub publication

- Push the exact release branch if required. Use the project's normal PR policy;
  wait for the latest PR-head checks and do not merge a superseded head.
- Reuse the existing review record covering the final source HEAD when later
  commits only freeze version metadata or release docs (per
  `docs/ai-workflow/VALIDATION.md`). Only spawn an extra read-only `research`
  subagent when packaging inputs/docs materially diverge or the maintainer
  explicitly asks for a release audit.
- After merge, verify main CI and that app inputs match the intended commit.
- Create an annotated Tag only after the final main identity is fixed. Do not
  move or overwrite a Tag.
- If any final-main build input changed, build the formal APK from final main.
  Reuse an intact verified candidate only after proving equality of all build
  inputs, including version, parameters, signing configuration, and any
  revision-derived metadata. Source-tree equality alone is insufficient.
  Bind identity/signature/ABI/hash and MuMu evidence to the exact final bytes;
  unchanged device/scenario evidence can be reused after checking current
  state, while changed state requires the affected scenarios again.
- Create a draft GitHub Release with APK, checksum, and release notes. Download
  the draft asset using authorized access and verify size, SHA-256, GitHub digest, ZIP, and
  signature before publication.
- Publish without overwriting older Releases. Verify `releases/latest` and the
  applicable update path and anonymous full asset download after publication.
  Follow the published-release workflow through Step A (`--mode index --promote-stable`),
  which updates both Gitee manifests to the GitHub URL within seconds. Then
  mirror the identical verified APK from the local machine by default using
  `--mode latest --local-apk <verified-apk> --upload-missing --promote-stable`
  (which disables Windows GCM credential prompts via `-c credential.helper=` and
  `GCM_INTERACTIVE=never`), or upload via Gitee web UI / `workflow_dispatch`
  with `mode=latest` and `promote_stable=true`.
  Check both public indexes for the same version and links, and check the mirror's
  anonymous full-download size and SHA-256 against the final APK. Cite matching
  run evidence when available. Record failures or pending steps separately from
  GitHub publication. Check remote state and authorization before manual repair.

## 7. Close the record

- Write one review with commit/Tag/CI IDs, toolchain, artifact hashes, MuMu
  first-install evidence, and the required GitHub URL. Report the Gitee index
  result and actual manual/stable versions separately from the APK mirror
  version; batch details apply only when selected. List unverified limits.
- Update `PROJECT_STATE.md` without overwriting parallel task notes.
- Commit release closing documentation on `dev` without moving the Tag, and
  deliver it to `main` via a normal PR (without `[skip ci]`) or fold it into the
  next routine `dev -> main` PR.
- Record the release review status in the final delivery report: note that the
  final-HEAD PR review record is reused by default, or include fact-checked
  findings if an extra release audit was explicitly run.

## L9 数据库函数指纹预检

双方在隔离库用同一份[采集 SQL](../../../../scripts/l9_catalog.sql)、`search_path = pg_catalog, public` 与 UTF-8 在只读事务导出 JSON（对函数完整定义与正文将 CRLF 转 LF 后算 MD5，保留签名、CRLF 标记及 `anon/authenticated/service_role/PUBLIC` 四项 EXECUTE 权限；路径不符或旧快照缺字段须重采）。在仓库根目录运行（设好 `$referencePort`、`$candidatePort` 与空目录 `$evidenceDir`；在线取证另按 L9 授权）：

```powershell
$env:PGCLIENTENCODING = 'UTF8'
$collect = @('-XqAtw', '-v', 'ON_ERROR_STOP=1', '-h', '127.0.0.1', '-U', 'postgres', '-d', 'feedback_test',
  '-c', 'BEGIN READ ONLY', '-c', 'SET LOCAL search_path = pg_catalog, public', '-f', 'scripts/l9_catalog.sql', '-c', 'ROLLBACK')
psql @collect -p $referencePort -o "$evidenceDir/reference.json"
if ($LASTEXITCODE -ne 0) { throw '参考快照采集失败' }
psql @collect -p $candidatePort -o "$evidenceDir/candidate.json"
if ($LASTEXITCODE -ne 0) { throw '候选快照采集失败' }
node scripts/compare_l9_catalog.mjs "$evidenceDir/reference.json" "$evidenceDir/candidate.json"
if ($LASTEXITCODE -ne 0) { throw 'L9 预检未通过' }
```

[离线对比入口](../../../../scripts/compare_l9_catalog.mjs)同时校验 CHECK 约束、扩展位置、迁移账本与 `recent_hashes` 列。合成回归在独立回环 PG16 建空库 `l9_catalog_test`，设 `L9_TEST_PGPORT` 后运行 `node --test supabase/tests/l9_catalog_test.mjs`。

## Lessons from v2.9.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-13-v2.9.0-发布复盘与防再犯清单.md).

- Include target drive free-space verification (recommend `>= 4 GB` on `D:`) in Stage 2 pre-flight, clean current-run rebuildable temp build/redownload directories per `开发与贡献.md` right after verifying draft/public/Gitee hashes, and check `emu_proc.poll() is not None` inside headless AVD boot loops so disk-space `FATAL` exits fail immediately instead of timing out.
- In Windows Python release scripts, resolve `.bat` CLIs (`flutter`, `pwsh`) with `shutil.which` before calling `subprocess`; if MuMu `uiautomator dump` outputs `UI hierchary dumped to:` causing `orca emulator ax` to report failure, fall back to reading `/sdcard/window_dump.xml` via `adb exec-out cat`.
- Inspect `git status --short` before committing a docs-only closing PR and revert any stray `ios/Runner/GeneratedPluginRegistrant.{h,m}` churn left by `flutter pub get` so the closing PR stays strictly within the fast docs-only CI allowlist.

## Lessons from v2.8.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-11-v2.8.0-发布复盘与防再犯清单.md).

- On headless Android SDK AVDs (`cx-journal-iso35`), Orca's default `-no-window` launch without `-gpu swiftshader_indirect` can produce black `SurfaceView` frames under both `adb screencap` and `adb emu screenrecord screenshot`; when capturing real Flutter screenshots on an isolated AVD, launch with `-no-window -gpu swiftshader_indirect` and guarantee `adb emu kill` cleanup in a `finally` block.
- Keep formal GitHub Release bodies (reused as Gitee `notes`) free of a redundant top version heading and start directly with `### 本版变化` plus concise bullets so older clients (`<= 2.7.0`, `140–180px` notes box) display the main changes on the first screen without scrolling.
- If `chaoxing-journal-site`'s `deploy` job sits in `waiting` after `sync` has already pushed the release commit, inspect the `deployments` status before cancelling; GitHub Pages environment queues can take ~10 minutes to finish deploying.

## Lessons from v2.7.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-09-v2.7.0-发布复盘与防再犯清单.md).

- On Windows, UCRT ignores IANA `TZ` names (`Asia/Shanghai`, `America/Los_Angeles`) and silently falls back to UTC `[0,0]` in both Dart VM and `flutter_tester.exe`. Local multi-timezone verification scripts must pass POSIX `TZ` strings (`CST-8`, `PST8`, `PDT7`) and assert real non-UTC process offsets before executing Flutter tests.
- When verifying recovery or mutation test suites, require `Expected:`, `Actual:/Which:`, `package:matcher` frames, and target test-file line frames inside the **same `[E]` failure block** so cross-block noise or unrelated runtime errors can never count as behavioral red-light proof.
- When a damaged same-owner archive coexists with proven active data during logout, isolate the active scope with a durable checkpoint fence (`retained_` archive slot + switch fence) before revoking credentials, use `readRaw` rather than `readString` across archive enumeration, and guard both native settings and overnight manual reminders whenever Stage 7/8 restore fails.
- Independent read-only visual QA must verify both Light and Dark themes explicitly (never assume the emulator launched in Dark mode) and check scrolled version/settings targets against the actual rendered screen.

## Lessons from v2.6.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-08-v2.6.0-发布复盘与防再犯清单.md).

- Keep `scripts/verify_local_gate.py`'s `dart analyze --fatal-infos` directory list strictly aligned with CI's `flutter analyze --no-pub` (including `pigeons/` and any new top-level Dart folders), because code generators like Pigeon 27.3.0 can silently ignore undefined annotation parameters that break CI static analysis.
- When verifying critical device interactions (such as `发送测试有声提醒`), match exact button labels in automation scripts and have an independent read-only visual QA pass verify the resulting UI feedback text rather than relying on script exit code alone.
- Confirm `git merge-base --is-ancestor origin/main HEAD` before freezing or setting `ARCHITECTURE.md` baseline commit so `check_docs_freshness.py` sees released Tag ancestry with zero warnings and freeze PRs merge cleanly.

## Lessons from v2.5.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-08-v2.5.0-发布复盘与防再犯清单.md).

- When a scheduler test exercises the real notification plugin with fixed dates, bind the service clock and the plugin's validation clock to the same instant. Keep the production plugin assertion and verify the scheduled UTC instant.
- On Windows, confirm the test process UTC offset before claiming cross-time-zone coverage. Use Linux CI runs to verify Shanghai and Los Angeles when the Windows Dart process reports the same offset for both.
- When a Windows Git archive contains non-ASCII paths, use UTF-8 extraction, disable line-ending conversion for that archive command, and compare exported bytes with the Git blobs before adding signing configuration.

## Lessons from v2.4.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-06-v2.4.0-发布复盘与防再犯清单.md).

- When parsing school timetable/calendar grids or rendering week-date headers, read weekday column order dynamically from table headers (never hardcode column 0 as Monday), test both Monday-first and Sunday-first term anchors (`firstDay` on Sunday), and include a versioned one-time idempotent cache migration (`weekdaySchema`) so existing users upgrade accurately without manual refresh.
- During pre-tag device visual QA, explicitly cross-check system date/weekday against rendered week-grid date headers, today highlight, and real course placement; any misalignment blocks tagging and returns to `dev` via a clean PR before rebuilding the final APK.
- When multiple `--dart-define` overrides can coexist (e.g. legacy `UPDATE_MANIFEST_URL` alongside split channel URLs), write explicit multi-define coexistence tests asserting the actual requested URLs match documented precedence.
- Keep shared shell chrome widgets (such as `JournalFloatingNavBar`) geometrically invariant across primary tabs; partial visual rollbacks must assert equal height and consistent chrome across tab switches.

## Lessons from v2.3.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-06-v2.3.0-发布复盘与防再犯清单.md).

- When integrating portals behind WebVPN/CAS, verify proxy-CAS login routes, `401` auth error mapping, and frontend AES-CBC padding/IV/salt rules against independent OpenSSL golden vectors, and reject body-preserving `307/308` redirects.
- When parsing composite `<id>&<name>` select values, single-page pager labels, or omitted list arrays on empty pages, strictly validate declared totals/page counts before accepting an empty list so error payloads never overwrite good cache or truncate multi-page data.
- Guard independent item-detail fetches (such as `gradeDetail()`) with a monotonic parent-refresh generation so slow concurrent responses cannot overwrite newer refresh caches.
- On Windows, place multi-line or `$`-interpolated release commands in standalone scratch `.ps1` scripts executed via `pwsh -NoLogo -NoProfile -File` (avoiding outer PowerShell 5.1 variable expansion and multi-line `python -c` parse errors).

## Lessons from v2.2.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-06-v2.2.0-发布复盘与防再犯清单.md).

- When combining Dart 3 `(a, b).wait` with typed retry/renewal handlers (such as `on CampusAuthException`), route parallel waits through a shared `ParallelWaitError` unwrapper so concurrent auth failures never bypass session renewal.
- When integrating multi-SPA external campus portals, verify each sub-app's public client config from its own official frontend entry (e.g. `/plat/` vs `/charge-app/`) without guessing or copying adjacent-app credentials.
- When cross-store cleanup retries (such as notification privacy cleanup) must trigger an independent store's replan even though the boolean setting itself did not change, expose a monotonic cleanup revision rather than relying solely on boolean transitions.
- During T3 `agent-device` inspection, always re-run `snapshot -i` after any dialog, long-press menu, or `back` transition because prior `@eN` refs expire immediately.
- Verify public latest Release status via `gh api repos/<owner>/<repo>/releases/latest` (not `gh release view --json isLatest`, which is unsupported), and switch immediately to local `--mode latest --local-apk --upload-missing` via T3 `request_secret` whenever the first cross-border GitHub Actions Gitee Step B upload triggers low-speed abort.

## Lessons from v2.1.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-05-v2.1.0-发布复盘与防再犯清单.md).

- When adding a `MethodChannel`-calling method to a shared service base class (such as `WidgetSnapshotService`), audit legacy test doubles for unmocked `FakeAsync` hangs and explicitly handle Android plugin `false` return values (not only thrown exceptions).
- When changing Android `RemoteViews` height budgets across legacy and API 31+ paths, keep one shared minimum-height/footer calculation and verify real `measure()`/`layout()` bounds at the minimum widget height (`110dp`) in `androidTest`.
- When making a top-level shell widget scrollable (e.g. `NavigationRail(scrollable: true)`), check wide-viewport tests for unscoped `find.byType(Scrollable)` / `scrollUntilVisible` collisions.

## Lessons from v2.0.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-04-v2.0.0-发布复盘与防再犯清单.md).

- After a major-version freeze, run the update policy and channel tests against the frozen version.
  Derive mock future versions from the app version in those tests.
- If a Tag run stops because checkout wrote the peeled commit into a local tag ref,
  preserve the remote annotated tag. Verify its object and peeled commit from a
  repaired checkout, then run the full release matrix with strict `--tag` metadata on
  that exact checkout. Record the workflow revision, requested tag, tag object, tested
  HEAD and the original failed run alongside the successful replay.
- For a major-version rollover, verify the website synchronizer and deployment checker
  accept the new version and catch stale versions. Read back the deployed manifest and
  match its version, size and SHA-256 against the released APK.

## Lessons from v1.99.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-03-v1.99.0-发布复盘与防再犯清单.md).

- On Windows, set `$env:TZ = 'UTC'` in the calling shell before launching `pwsh`
  (never nest double quotes inside single-quoted `pwsh -Command '...'`) and echo
  `$env:TZ` on line 1 of the gate log so a stripped-quote error can never silently
  run the local timezone instead of UTC.
- Explicitly pin `JAVA_HOME` to the local JDK 17 installation (e.g.
  `D:\campus-tools\jdk17.0.21_0`) in formal APK build scripts and log `java -version`;
  do not assume system `PATH` `java` matches CI's JDK 17.
- If a `push` CI run on `main` or a newly pushed Tag does not queue within 5–10
  minutes, check `githubstatus.com` first; during GitHub Actions webhook delays,
  `gh workflow run flutter-checks.yml --ref <tag>` executes the same strict
  `--tag` matrix when the workflow at that Tag can verify the checkout. If the
  workflow at the Tag fails on checkout, follow the replay procedure above.
- Record pre-flight `GITEE_TOKEN` availability and `chaoxing-journal-site` backup
  workflow authorization before publishing so Gitee local fallback or website
  sync gaps are flagged upfront rather than discovered after Step B fast-fail.

## Lessons from v1.98.0

See the [release retrospective](../../../../docs/archive/reviews/2026-12-03-v1.98.0-发布复盘与防再犯清单.md).

- Check device readiness via `orca emulator devices --json` / `orca emulator attach`
  while final-main CI runs (historical T3 `device_close` workflow migrated to Orca
  CLI on 2026-12-10), and always run `orca emulator kill` on data-preserving MuMu
  and Huawei devices after verification (`orca emulator shutdown` on isolated AVDs)
  so helper processes never linger across turns or threads. Confirm each target by
  `firstInstallTime` (and serial for Huawei) before any data-preserving install.
- Use the paired Android SDK AVDs (`cx-journal-iso35` + `cx-journal-fb015-peer35`)
  for all dual-device offline / airplane-mode / Wi-Fi-off scenarios; never cut
  network on MuMu TCP instances.
- When a draft APK transfer stalls, read the asset state. A `starter` asset
  without a digest can be removed from the draft after stopping its uploader
  and rechecking the asset ID and state. Keep the draft and checksum asset.
  Retry the same APK through a verified network path and require GitHub's
  digest plus an authenticated full download before publication.
- `release: published` now runs index-only Step A (`--mode index --promote-stable`)
  and skips cross-border Actions APK upload by default; the publisher runs local
  `--mode latest --local-apk <verified-apk> --upload-missing --promote-stable`
  (where `publish_manifests` clears `credential.helper` and sets
  `GCM_INTERACTIVE=never` to prevent Windows Git Credential Manager hangs).
  If a manifest push still stalls externally, confirm the attachment and public
  index first and run `workflow_dispatch(mode=latest)` to verify the existing
  asset and switch the manifests.

## Lessons from v1.97.0

Read `docs/archive/reviews/2026-12-01-v1.97.0-发布复盘与防再犯清单.md` for the full
record. The items below are the standing gates this skill enforces.

- Update `PROJECT_STATE.md` only after remote objects are verified. Every
  "released" claim needs the Release API response, Tag resolution and CI
  status. Local Tag refs may be stale: confirm with
  `git ls-remote --tags origin <tag>` and resolve to the commit, instead of
  relying on a batch `git fetch --tags`.
- Verify persistence before the first secret-bearing upload. Android
  `SharedPreferences.apply()` and plugin channel returns are not durable
  receipts. The first push waits for fsync, atomic replace and directory fsync
  to complete natively.
- Rebuilding sync metadata must preserve pending deletions, tombstones and
  item versions. Write the retention matrix for these three before coding the
  rebuild path.
- An upload protocol whose ACK can be lost must distinguish its own earlier
  write from a peer edit on retry, e.g. an HMAC writer proof inside the
  encrypted payload. Otherwise a later local delete can be resurrected as a
  delete conflict.
- Recovery must work when the old key slot is missing, unreadable or
  undecodable. Auxiliary cleanup inside logout, delete or disable flows must
  not abort the main state transition.
- Tests involving "today", "same day" or "this week" inject a fixed clock and
  rerun in at least three timezones. On this Windows host, run serial Flutter
  tests in the local timezone and leave UTC enforcement to CI or the full gate
  script; do not override `TZ` in the shell, which triggers the native asset
  hook rebuild warning.
- Plan the Gitee upload-timeout fallback (local upload of the same APK,
  anonymous full redownload and hash check, then primary switch) as a normal
  branch, and the website backup sync when the dispatch token is absent.

## Known time sinks

- Rediscovering paths or versions already stated in current docs: use the
  release ledger and query only live remote occupancy.
- Repeated full suites after isolated docs/workflow edits: reuse matching
  evidence or run the affected suite.
- Long-output `gh run watch` polling: use compact `gh run view --json` status
  checks at meaningful intervals.
- Pushing a fix, watching CI, then adding a one-line style/docs fix repeatedly:
  batch fixes and let superseded intermediate runs be canceled.
- Repeatedly downloading the same APK for metadata: use small API/HEAD checks
  for interim status. Keep the required draft and public full-byte download
  verification; HEAD is not a substitute, and CI does not verify downloads
  unless that exact remote artifact and digest are covered by its real job.
