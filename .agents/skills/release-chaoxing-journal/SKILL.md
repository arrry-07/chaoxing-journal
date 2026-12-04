---
name: release-chaoxing-journal
description: "学习通课业手记（arrry-07/chaoxing-journal）专属版本冻结、原签名 APK 打包、MuMu 保数据覆盖验收、GitHub Release 发布与 Gitee 更新清单同步全流程门禁。触发场景：发版、打正式包/自测预览包、升级构建号、核验签名与 SHA-256、更新通道排查（release, version freeze, sign APK, MuMu acceptance, update manifest）。不用于：日常 dev 局部代码修改、纯文档润色或非本项目的发版。"
---

# Release Chaoxing Journal

## Core principle

Treat release as controlled evidence transfer. Bind every claim to the current
commit, APK hash, device, and remote object.

Use `verified-delivery` for general delivery evidence and the approved project plan for implementation scope. This skill adds project-specific gates and time controls.

## Start here

1. Check branch/status, then read `AGENTS.md`,
   `docs/ai-workflow/PROJECT_STATE.md`, `docs/ai-workflow/VALIDATION.md` when
   present, and the applicable release/update guide. Determine the requested
   endpoint before checking remote release state; docs-only work needs no
   version-occupancy query or app build. For Stage 2 formal releases, complete
   one upfront pre-flight check (version/buildCode occupancy, T3 device claim
   readiness, local `GITEE_TOKEN` availability without echoing, and website
   backup sync authorization) before freezing.
2. Preserve unrelated changes; never stage the whole dirty worktree.
3. Continue one compact ledger per delivery scope: version/build code, base commit, included changes,
   evidence fingerprint, APK hash, device, GitHub objects, Gitee manifests, and
   unresolved limits.
4. Classify the stage as `implement`, `freeze/build`, `device acceptance`,
   `GitHub publish`, or `Gitee distribution`. Read only the matching part of
   [release-runbook.md](references/release-runbook.md), plus
   [gitee-distribution.md](references/gitee-distribution.md) for update work.

## Pace contract

- Batch related fixes. Judge each result by its actual source/dependency/test
  inputs, command, environment, target, and intact original log. A different
  commit ID alone does not invalidate content-based tests; Git-sensitive
  commands and current CI statuses remain bound to their actual revisions.
- Run focused tests while editing. Use the current commands and shell examples
  in `docs/ai-workflow/VALIDATION.md`. Run the required full gate for shared
  contracts and at the final PR/release integration point. After a local
  correction, rerun affected tests and device checks, then verify remaining
  evidence against its inputs. Bind release CI and artifacts to the actual
  source and version. Keep all required timezone and Android CI coverage.
- Target one PR-head cycle, one final-main cycle, and Tag checks. Cancel only
  superseded non-final runs. When `origin/main` is already an ancestor of a
  reviewed `dev` head and Stage 2 is authorized, freeze directly on `dev` into
  a single `dev -> main` freeze PR (reusing the reviewed `dev` audit when only
  version metadata and release docs changed) instead of opening two back-to-back
  PRs. After pushing the immutable release Tag, overlap creating the Draft
  GitHub Release, uploading assets, and authenticated draft redownload
  verification with the running Tag CI, while keeping Tag CI `success` as a
  hard prerequisite before publishing (`--draft=false --latest`).
- For release review, reuse the existing review record covering the final source
  HEAD when subsequent commits only freeze version metadata or release docs
  (per `docs/ai-workflow/VALIDATION.md`). Only dispatch a read-only release
  audit subagent when packaging inputs/docs materially diverge or the maintainer
  explicitly requests one.
- For docs/workflow-only work, run affected checks and one final main CI; `flutter-checks.yml`
  automatically runs a fail-closed fast check (metadata, repo safety (`--worktree`), Python
  suites, L0 doc budget) on docs/skills-only PRs targeting `main` while forcing
  the full matrix on code/freeze/script/workflow changes, `workflow_dispatch`,
  and Tag CI.
- Group release closing documentation into one edit that does not move the Tag;
  because `main` enforces PR + required CI with zero bypass, deliver closing
  docs via `dev` into a normal PR (never push directly to `main` and never add
  `[skip ci]` to a PR targeting `main`).
- Treat GitHub Release as mandatory for every formal package. Every published
  Release triggers the repository's two-step progressive Gitee sync: Step A
  updates the small index within seconds, and Step B makes one bounded upload
  attempt (`mode=latest --upload-missing --upload-retries 0 --upload-timeout 240`
  plus low-speed abort) to automatically mirror the verified APK to Gitee Release
  and switch `update-manual.json` to Gitee primary + GitHub backup after
  anonymous full redownload verification. Disclose this coupled effect before
  publishing if the user restricts distribution to GitHub. An explicit exclusion
  of any Gitee write requires resolving that conflict before publication.
  Separate manual index writes or `--promote-stable` runs require authorization;
  if the first automatic Step B attempt stalls or times out, inspect remote
  asset state and switch immediately to local `--mode latest --local-apk <verified-apk> --upload-missing`
  (which disables Windows GCM prompts) or web upload + `workflow_dispatch(mode=latest)`
  instead of repeating multi-attempt remote timeouts. Never upload or redownload
  every historical package.
- When infrastructure retries produce no new evidence, diagnose the current
  state before changing method or reporting a blocker. Retry counts are not
  permission to bypass a required gate; external-write timeouts require an
  object-state check before repeating the write.
- Use stage checkpoints rather than a fixed wall-clock deadline. Spend less by
  batching and evidence reuse, never by skipping a release gate.

## Hard gates

- Freeze a coherent source state after checking remote Tags/Releases and
  `versionCode`; Tags and APKs are immutable.
- Build from `lib/main.dart` with locked dependencies and the original package
  and signer. Verify identity, SDK, ABI, signature, ZIP, alignment, and SHA-256.
- Confirm each device's role with the
  [device roles](references/release-runbook.md#device-roles) table before any
  install; T3 labels and old serials are hints only. Use the data-preserving
  MuMu `学习通` instance; the Huawei physical device may be used proactively
  when connected (maintainer authorization 2026-12-02). Never uninstall or
  clear either; single-device destructive/fresh-install/reset tests may use a
  single isolated AVD (such as `cx-journal-iso35`), while all dual-device sync
  and offline / airplane-mode / Wi-Fi-off scenarios go strictly to the paired
  host-pipe Android SDK AVDs (`cx-journal-iso35` + `cx-journal-fb015-peer35`,
  never disconnect network on MuMu instances). For both MuMu emulator and physical devices, drive app
  launch, taps, swipes, text entry, and screenshots through T3 `device_list` ->
  `device_open` and its bound `agent-device` CLI (never hand-rolled `adb shell input`/`screencap`
  scripts; reserve `adb` for `install -r`, `pm path`, `dumpsys`, and `logcat`),
  and call `device_close(shutdown=false)` on data-preserving devices as soon as
  acceptance ends or before switching threads (`shutdown=true` for temporary
  isolated AVDs). Inspect representative original screenshots in the current
  session and record the observed behavior. Delegate read-only visual inspection when the reviewer
  lacks access to the originals, batch review is useful, or independent visual
  review was requested. Bind findings to the original screenshots.
- A candidate is not final until bound to final main. Rebuild when any build
  input changed; promote an intact candidate only with recorded equality of
  all build inputs, including revision-derived metadata and private build
  configuration, not just the source tree. Bind GitHub, device, and APK
  evidence to that hash. After every formal GitHub publication, record the
  public Gitee index result and the mirror result separately. Confirm the
  mirrored APK by anonymous full download matching the final size and SHA-256.
  Report pending or failed checks as such. GitHub retains its verified status.
- Missing, mismatched, or failed required evidence stops the corresponding
  publication step. Record optional gaps and current accepted limits without
  marking them passed; never update a manifest to hide a missing asset.
- Formal releases always bump `Y` (`<= 99`, rolling over to `X+1.0.0`) and automatically update `update-manual.json`; `update-stable.json` advances only when `--promote-stable` is explicitly enabled for major updates or urgent hotfixes, while new dev revisions bump `Z` without `-dev.N`. For a same-revision local MuMu preview, follow the [version and build-code rules](../../../docs/ai-workflow/VALIDATION.md#版本号与迭代分级规则).

## Completion

Report the changed scope, version/build code, commit, CI runs, candidate/final
APK hashes, MuMu evidence, and the required GitHub URL. For every formal release
report the Gitee index result and actual manual/stable versions separately
from the APK mirror version. Include batch upload/retention details only when
selected. List every unverified item. Note the release review status (reusing
the final-HEAD PR review record by default, or appending fact-checked findings
only when an extra release audit was explicitly run).

## Automatic retrospective (standing rule)

After every formal release is published and verified, run a retrospective
without waiting for a reminder. It belongs to this release's closing
documentation and ships through the normal `dev -> main` PR.

- Record evidenced workflow and technical problems, root causes, rule fixes
  and the pre-release checklist for next time, named
  `YYYY-MM-DD-vX.Y.Z-发布复盘与防再犯清单.md` beside the release review, linked
  from `PROJECT_STATE.md` and the skill entry that uses it.
- Write back only reusable gates into this skill's references. Do not copy the
  whole checklist per version or touch unrelated rules. See the `Lessons from
  v1.97.0` section in `references/release-runbook.md` for the pattern.
- Report every rule and documentation file the retrospective changed, with
  what changed, in the final reply so the maintainer can veto unwanted edits.
  User preferences, authorization scope and model-routing rules change only on
  an explicit maintainer request.
