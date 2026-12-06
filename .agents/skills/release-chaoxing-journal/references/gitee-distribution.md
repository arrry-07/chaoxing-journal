# Gitee Distribution

Use this reference for update-channel changes, Gitee Release work, optional
batch synchronization, manifest failures, or client fallback behavior.

## Current contract

- Gitee repository: `arrry-07/chaoxing-journal-updates`.
- Client manifests:
  `https://raw.giteeusercontent.com/arrry-07/chaoxing-journal-updates/raw/master/update-stable.json`
  and `update-manual.json`.
- Disclose both automatic Gitee writes before a GitHub-only release. Resolve any explicit restriction on Gitee writes before publishing.
- GitHub Release is mandatory for every formal package. Every published
  Release triggers the two-step progressive Gitee sync. Step A
  (`--mode index --promote-stable`) points both manifests to the same formal
  version on GitHub. Step B (`--mode latest --promote-stable --upload-missing`)
  verifies the anonymous Gitee APK download and switches both manifests to
  Gitee primary + GitHub backup. For an authorized manual run, explicitly set
  `promote_stable=true` when it needs to advance the stable manifest.
- The workflow subscribes only to `release: published` and `workflow_dispatch`
  (never `schedule`). `release: published` runs Step A (`mode=index`) followed
  by Step B (`mode=latest --upload-missing --upload-retries 0 --upload-timeout 240`
  with low-speed abort so cross-border stalls fail fast in 1 attempt instead of
  looping 3x10 min); `workflow_dispatch` supports `index`, `latest`, and `seed`
  (with `--upload-missing` enabled for non-index modes).
- Index mode reads Release metadata, `SHA256SUMS.txt`, and the Tag's pubspec
  version without downloading/uploading APK bytes.
- `--upload-missing` creates the Gitee Release and uploads the verified APK
  only when absent, skips idempotently when the exact matching APK already
  exists, and aborts on mismatched or duplicate APK attachments. If GitHub
  Actions hits a cross-border upload stall on that first Step B attempt, Step A
  keeps both GitHub-backed manifests live while the publisher switches
  to uploading the identical verified APK locally (`--mode latest --local-apk <path> --upload-missing --promote-stable`,
  which runs with `-c credential.helper=` and `GCM_INTERACTIVE=never` to avoid
  Windows GCM blocks) or via Gitee web backend + `workflow_dispatch(mode=latest)`.
- In batch mode, historical releases are checked for existence and matching
  attachment name. Do not redownload every historical APK. The latest manual
  APK gets one anonymous full download and SHA-256 verification before
  manifests change. Index mode does not inspect or redownload assets.
- Default retention is three APK Releases. Protect stable, manual, and the
  newest required mirror. Older versions remain available from GitHub.
- An unmirrored manifest uses the GitHub release as `apkUrl` and omits
  `backupApkUrl`. A verified Gitee mirror uses Gitee as primary and the
  same-version GitHub asset as backup. Both carry size, SHA-256, package, and
  version identity.

## Manual recovery after an automatic mirror failure

1. Check the failed run and current remote attachment first. For an authorized
   repair, use the exact published APK and its verified size, SHA-256 and signer.
2. Confirm the Gitee Release tag and filename:
   `chaoxing-journal-VERSION.apk`.
3. Before browser upload, ensure the Chrome automation extension has
   file-URL access. If not, ask the user to enable it rather than changing
   browser permissions silently.
4. Create/reuse the Gitee Release and upload only the newest APK. Confirm the
   attachment card shows the expected size and filename.
5. Wait for Gitee's upload state to clear, then submit the Release. Verify the
   public release page exposes the APK.
6. Do not repeat the upload when the attachment already exists unless its
   identity is proven wrong. Do not overwrite historical assets.
7. After the selected Gitee Release is public, confirm GitHub
   `releases/latest` points to the intended batch target. Trigger one
   `workflow_dispatch` with `mode=latest`, `retention=3`, and `promote_stable=true`.
8. Seed remains a one-time repair operation. Stop and reconcile the release
   selection instead of hand-editing manifests when the target is missing.

## Trigger verification

For a seed or recovery run:

```powershell
gh workflow run gitee-release-sync.yml `
  --repo arrry-07/chaoxing-journal --ref main `
  -f mode=seed -f tags="vOLD1,vOLD2,vCURRENT" -f retention=3
```

Use compact polling:

```powershell
gh run view RUN_ID --repo arrry-07/chaoxing-journal `
  --json status,conclusion,jobs,url
```

Treat seed as a one-time/repair operation. Batch runs use `mode=latest`; do not
use seed to repeat large historical transfers during normal operation.

## Failure routing

- `setup-android` or `sdkmanager` failure: use the runner's preinstalled Android
  SDK path; pin `aapt`/`apksigner` build-tools instead of relying on `PATH` or
  newest version.
- Signature mismatch: verify the public APK hash locally with the pinned tool;
  check output stream and certificate parsing before declaring the APK wrong.
- Upload connection stalls: inspect the automatic run and remote attachment
  before retrying. Use the manual recovery steps for an authorized repair.
- Gitee batch download timeout: retry once after reading the run and remote
  asset state. Repeated failure requires a network/rate-limit diagnosis; never
  publish a manifest from partial bytes.
- Missing Gitee Release/attachment: stop before manifest generation and upload
  the exact final APK once.
- Release count above limit: re-list Releases by API; ensure protected stable and
  manual identities remain. Malformed or unknown APK Tags require explicit
  handling before claiming a three-package cap.
- Manifest/raw cache mismatch: wait for the script's bounded verification; do
  not commit a second speculative manifest. Report partial state if propagation
  ultimately fails.
- Git push/Gitee API failure: confirm remote state before retrying; do not expose
  the token in URLs, argv, files, or logs.

## Offline tests

Run when the synchronizer or workflow changes:

```powershell
python scripts/test_gitee_release_sync.py
python scripts/test_gitee_workflow.py
python -m py_compile scripts/gitee_release_sync.py
actionlint .github/workflows/gitee-release-sync.yml
```

Bind tests to observable invariants:

- historical assets produce no full download;
- only latest manual is fully downloaded;
- missing/wrong/multiple APK attachments stop publication;
- same-version note refresh uses a valid lower previous version;
- automatic index and mirror phases advance both channels without rolling back either;
- pruning protects stable/manual and does not exceed the cap;
- retries remain idempotent;
- no Token appears in commands or output.

## Final acceptance for a Gitee batch

- `stable` and `manual` public URLs return HTTP 200 with expected identities.
- Latest Gitee APK has the GitHub size and SHA-256.
- Historical attachments are present with exact names; do not claim their bytes
  were rehashed when policy intentionally skipped that download.
- Gitee APK Release count is within the approved limit.
- After a verified automatic mirror, both manifests point to the same version
  with Gitee as primary and the corresponding GitHub APK as backup.
- MuMu from the installed previous client checks updates through the Gitee
  manifest and reaches the expected current-version result.
- Record the actual workflow run, release IDs/URLs, manifest values, and any
  remaining external-network limitation.
- If the automatic mirror fails, report the URLs for both channels and mirror status.
  Claim domestic APK availability once its anonymous full download matches the
  published size and SHA-256. Record GitHub publication separately.
