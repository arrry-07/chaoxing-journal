#!/usr/bin/env python3
"""Publish the GitHub-backed index or verify a Gitee APK batch.

Index mode reads only release metadata, checksum text and the Tag's version
file. Batch mode checks historical assets without redownloading them; the
latest manual APK is downloaded anonymously and verified before switching from
the GitHub URL to a Gitee mirror.

Gitee is an optional batched mirror. GitHub Releases remain mandatory for every
formal package.
"""

from __future__ import annotations

import argparse
import base64
from dataclasses import dataclass, replace
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from typing import Any, Callable, Iterable
import urllib.error
import urllib.parse
import urllib.request
import zipfile


GITHUB_OWNER = "arrry-07"
GITHUB_REPO = "chaoxing-journal"
GITEE_OWNER = "arrry-07"
GITEE_REPO = "chaoxing-journal-updates"
GITHUB_API = "https://api.github.com"
GITEE_API = "https://gitee.com/api/v5"
GITEE_REPOSITORY_URL = "https://gitee.com/arrry-07/chaoxing-journal-updates"
GITEE_RAW_BASE = (
    "https://raw.giteeusercontent.com/"
    "arrry-07/chaoxing-journal-updates/raw/master"
)
APPLICATION_ID = "com.example.studyassistant.journal"
SIGNER_SHA256 = (
    "d36a571510e046dd196d7384f849f82b4fcff05ce3affb334765d5c752265d8a"
)
MAX_DOWNLOAD_BYTES = 256 * 1024 * 1024
MAX_JSON_BYTES = 2 * 1024 * 1024
GITEE_UPLOAD_TIMEOUT_SECONDS = 600
GITEE_UPLOAD_RETRIES = 2
GITEE_UPLOAD_RETRY_BACKOFF_SECONDS = 3.0
GITEE_UPLOAD_SPEED_TIME_SECONDS = 60
GITEE_UPLOAD_SPEED_LIMIT_BYTES = 32768
USER_AGENT = "chaoxing-journal-gitee-sync/1.0"
VERSION_FILE_PATH = "study_assistant-1.1.0/local_app/pubspec.yaml"
# Project patch labels include 01-09. Preserve that spelling in Tags/URLs,
# compare their integer value, and keep malformed padded versions rejected.
TAG_PATTERN = re.compile(r"^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0[1-9]|0|[1-9]\d*)$")
RAW_VERSION_PATTERN = re.compile(r"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0[1-9]|0|[1-9]\d*)$")


class SyncError(RuntimeError):
    """A safe, user-facing synchronization error."""


@dataclass(frozen=True)
class ReleaseArtifact:
    tag: str
    version_name: str
    version_code: int
    apk_name: str
    size: int
    sha256: str
    notes: str
    github_release_url: str


@dataclass(frozen=True)
class GiteeRelease:
    release_id: int
    tag: str
    assets: tuple[dict[str, Any], ...]
    body: str = ""


def version_tuple(value: str) -> tuple[int, int, int]:
    match = RAW_VERSION_PATTERN.fullmatch(value)
    if match is None:
        raise ValueError("Version must contain major.minor.patch; patch may use 01-09.")
    major, minor, patch = match.groups()
    return (int(major), int(minor), int(patch))


def tag_tuple(tag: str) -> tuple[int, int, int]:
    match = TAG_PATTERN.fullmatch(tag)
    if match is None:
        raise ValueError("Tag must match vX.Y.Z.")
    major, minor, patch = match.groups()
    return (int(major), int(minor), int(patch))


def version_from_tag(tag: str) -> str:
    tag_tuple(tag)
    return tag[1:]


def is_managed_tag(tag: str) -> bool:
    return TAG_PATTERN.fullmatch(tag) is not None


def parse_tags(value: str) -> list[str]:
    tags = [part.strip() for part in re.split(r"[\s,]+", value) if part.strip()]
    if not tags:
        return []
    if len(set(tags)) != len(tags):
        raise ValueError("Seed tags must not contain duplicates.")
    for tag in tags:
        tag_tuple(tag)
    return sorted(tags, key=tag_tuple)


def _release_key(release: ReleaseArtifact) -> tuple[tuple[int, int, int], int]:
    return version_tuple(release.version_name), release.version_code


def choose_manual_release(releases: Iterable[ReleaseArtifact]) -> ReleaseArtifact:
    values = list(releases)
    if not values:
        raise ValueError("At least one release is required.")
    return max(values, key=_release_key)


def choose_effective_manual_release(
    current: ReleaseArtifact | None,
    releases: Iterable[ReleaseArtifact],
) -> ReleaseArtifact:
    candidate = choose_manual_release(releases)
    if current is None:
        return candidate
    if (
        candidate.tag == current.tag
        and candidate.version_name == current.version_name
        and candidate.version_code == current.version_code
        and candidate.apk_name == current.apk_name
        and candidate.size == current.size
        and candidate.sha256 == current.sha256
    ):
        return current
    if _release_key(current) > _release_key(candidate):
        return current
    return candidate


def choose_stable_release(
    current: ReleaseArtifact,
    candidate: ReleaseArtifact,
    *,
    promote_stable: bool = False,
) -> ReleaseArtifact:
    if not promote_stable:
        return current
    if (
        _release_key(candidate) >= _release_key(current)
        and candidate.version_code > current.version_code
    ):
        return candidate
    return current


def select_latest_stable_release(
    releases: Iterable[dict[str, Any]],
) -> dict[str, Any]:
    candidates = [
        release
        for release in releases
        if release.get("draft") is False
        and release.get("prerelease") is False
        and is_managed_tag(str(release.get("tag_name", "")))
    ]
    if not candidates:
        raise SyncError("No public non-draft release was available.")
    return max(
        candidates,
        key=lambda release: tag_tuple(str(release["tag_name"])),
    )


def choose_previous_manual(
    target: ReleaseArtifact,
    *,
    current_manual: ReleaseArtifact | None,
    artifacts: Iterable[ReleaseArtifact],
    current_stable: ReleaseArtifact,
) -> ReleaseArtifact:
    if (
        current_manual is not None
        and _release_key(current_manual) < _release_key(target)
    ):
        return current_manual
    prior = [
        item
        for item in artifacts
        if _release_key(item) < _release_key(target)
    ]
    if not prior and _release_key(current_stable) < _release_key(target):
        prior = [current_stable]
    if not prior:
        raise SyncError("No prior release was available for manual manifest.")
    return max(prior, key=_release_key)


def canonical_github_apk_url(
    repository: str,
    release: ReleaseArtifact,
) -> str:
    return (
        f"https://github.com/{repository}/releases/download/"
        f"{release.tag}/{release.apk_name}"
    )


def canonical_gitee_apk_url(
    repository: str,
    release: ReleaseArtifact,
) -> str:
    return (
        f"https://gitee.com/{repository}/releases/download/"
        f"{release.tag}/{release.apk_name}"
    )


def build_manifest(
    release: ReleaseArtifact,
    *,
    gitee_repository: str,
    github_repository: str,
    gitee_verified: bool = True,
) -> dict[str, Any]:
    github_url = canonical_github_apk_url(github_repository, release)
    manifest = {
        "versionCode": release.version_code,
        "versionName": release.version_name,
        "apkUrl": (
            canonical_gitee_apk_url(gitee_repository, release)
            if gitee_verified
            else github_url
        ),
        "sha256": release.sha256,
        "applicationId": APPLICATION_ID,
        "notes": release.notes,
        "size": release.size,
    }
    if gitee_verified:
        manifest["backupApkUrl"] = github_url
    return manifest


def parse_checksum(text: str, apk_name: str) -> str:
    matches: list[str] = []
    for raw_line in text.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        match = re.fullmatch(r"([0-9a-fA-F]{64})\s+\*?(.+)", line)
        if match is None:
            raise ValueError("SHA256SUMS contains a malformed line.")
        if match.group(2).strip() == apk_name:
            matches.append(match.group(1).lower())
    if len(matches) != 1:
        raise ValueError("SHA256SUMS must contain exactly one matching APK.")
    return matches[0]


def select_retained_tags(
    tags: Iterable[str],
    *,
    stable_tag: str,
    manual_tag: str,
    limit: int,
) -> set[str]:
    if limit < 3 or limit > 5:
        raise ValueError("Retention limit must be between 3 and 5.")
    tag_tuple(stable_tag)
    tag_tuple(manual_tag)
    managed = sorted(
        {tag for tag in tags if is_managed_tag(tag)},
        key=tag_tuple,
        reverse=True,
    )
    if stable_tag not in managed or manual_tag not in managed:
        raise ValueError("Stable and manual releases must both exist.")
    keep = {stable_tag, manual_tag}
    for tag in managed:
        if len(keep) >= limit:
            break
        keep.add(tag)
    return keep


def redact_secret(value: str, secret: str) -> str:
    if not secret:
        return value
    return value.replace(secret, "[REDACTED]")


def curl_config_quote(value: str) -> str:
    escaped = (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", "\\r")
        .replace("\n", "\\n")
    )
    return f'"{escaped}"'


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while True:
            chunk = stream.read(1024 * 1024)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def safe_io_error(url: str, status: int | None = None) -> SyncError:
    parsed = urllib.parse.urlsplit(url)
    safe_url = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
    if status is None:
        return SyncError(f"Could not read {safe_url}.")
    return SyncError(f"HTTP {status} from {safe_url}.")


class HttpClient:
    def __init__(
        self,
        *,
        github_token: str,
        gitee_token: str,
        upload_timeout: int = GITEE_UPLOAD_TIMEOUT_SECONDS,
        upload_retries: int = GITEE_UPLOAD_RETRIES,
        upload_speed_limit: int = GITEE_UPLOAD_SPEED_LIMIT_BYTES,
        upload_speed_time: int = GITEE_UPLOAD_SPEED_TIME_SECONDS,
    ) -> None:
        self._github_token = github_token
        self._gitee_token = gitee_token
        self._upload_timeout = upload_timeout
        self._upload_retries = upload_retries
        self._upload_speed_limit = upload_speed_limit
        self._upload_speed_time = upload_speed_time

    def _headers(self, token: str, extra: dict[str, str] | None = None) -> dict[str, str]:
        headers = {
            "Accept": "application/json",
            "User-Agent": USER_AGENT,
        }
        if token:
            headers["Authorization"] = f"Bearer {token}"
        if extra:
            headers.update(extra)
        return headers

    def _request(
        self,
        method: str,
        url: str,
        *,
        token: str = "",
        data: bytes | None = None,
        headers: dict[str, str] | None = None,
        max_bytes: int = MAX_JSON_BYTES,
        allow_not_found: bool = False,
        timeout: int = 60,
    ) -> tuple[int, bytes, str]:
        request = urllib.request.Request(
            url,
            data=data,
            method=method,
            headers=self._headers(token, headers),
        )
        try:
            with urllib.request.urlopen(request, timeout=timeout) as response:
                status = response.status
                final_url = response.geturl()
                if urllib.parse.urlsplit(final_url).scheme != "https":
                    raise SyncError("Network redirect downgraded from HTTPS.")
                content_length = response.headers.get("Content-Length")
                if content_length is not None:
                    try:
                        if int(content_length) > max_bytes:
                            raise SyncError("Remote response exceeded the size limit.")
                    except ValueError:
                        raise SyncError("Remote response had an invalid size.")
                body = response.read(max_bytes + 1)
                if len(body) > max_bytes:
                    raise SyncError("Remote response exceeded the size limit.")
                return status, body, response.headers.get("Content-Type", "")
        except urllib.error.HTTPError as error:
            if allow_not_found and error.code == 404:
                return 404, b"", error.headers.get("Content-Type", "")
            raise safe_io_error(url, error.code) from None
        except urllib.error.URLError:
            raise safe_io_error(url) from None
        except TimeoutError:
            raise safe_io_error(url) from None

    def github_json(
        self,
        path: str,
        *,
        method: str = "GET",
        payload: dict[str, Any] | None = None,
    ) -> Any:
        body = None
        headers = None
        if payload is not None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            headers = {"Content-Type": "application/json"}
        _, response, _ = self._request(
            method,
            f"{GITHUB_API}{path}",
            token=self._github_token,
            data=body,
            headers=headers,
        )
        try:
            return json.loads(response.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise SyncError("GitHub returned invalid JSON.") from None

    def gitee_json(
        self,
        path: str,
        *,
        method: str = "GET",
        payload: dict[str, Any] | None = None,
        allow_not_found: bool = False,
    ) -> Any:
        body = None
        headers = None
        if payload is not None:
            body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            headers = {"Content-Type": "application/json"}
        status, response, _ = self._request(
            method,
            f"{GITEE_API}{path}",
            token=self._gitee_token,
            data=body,
            headers=headers,
            allow_not_found=allow_not_found,
        )
        if status == 404 or not response:
            return None
        try:
            return json.loads(response.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise SyncError("Gitee returned invalid JSON.") from None

    def gitee_upload(
        self,
        path: str,
        *,
        file_path: Path,
        already_uploaded: Callable[[], bool] | None = None,
    ) -> Any:
        curl = shutil.which("curl")
        if curl is None:
            raise SyncError("curl is required for Gitee APK uploads.")
        url = f"{GITEE_API}{path}"
        token_config = curl_config_quote(
            f"access_token={self._gitee_token}"
        )
        command = [
            curl,
            "-q",
            "--silent",
            "--show-error",
            "--fail-with-body",
            "--ipv4",
            "--http1.1",
            "--header",
            "Expect:",
            "--connect-timeout",
            "30",
            "--max-time",
            str(self._upload_timeout),
        ]
        if self._upload_speed_limit > 0 and self._upload_speed_time > 0:
            command.extend(
                [
                    "--speed-time",
                    str(self._upload_speed_time),
                    "--speed-limit",
                    str(self._upload_speed_limit),
                ]
            )
        command.extend(
            [
                "--config",
                "-",
                "--form",
                f"file=@{file_path};type=application/vnd.android.package-archive",
                "--write-out",
                "\n%{http_code} %{size_upload} %{speed_upload}",
                url,
            ]
        )
        for attempt in range(self._upload_retries + 1):
            if (
                attempt > 0
                and already_uploaded is not None
                and already_uploaded()
            ):
                return None
            try:
                result = subprocess.run(
                    command,
                    input=f"form-string = {token_config}\n",
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=self._upload_timeout + 30,
                    check=False,
                )
            except subprocess.TimeoutExpired:
                if attempt < self._upload_retries:
                    time.sleep(GITEE_UPLOAD_RETRY_BACKOFF_SECONDS * (attempt + 1))
                    continue
                if already_uploaded is not None and already_uploaded():
                    return None
                raise safe_io_error(url) from None
            response_text, separator, metrics_text = result.stdout.rstrip().rpartition(
                "\n"
            )
            if not separator:
                response_text = ""
                metrics_text = result.stdout.strip()
            metrics = metrics_text.split()
            status = None
            uploaded = None
            speed = None
            if metrics:
                try:
                    status = int(metrics[0])
                except ValueError:
                    pass
            if len(metrics) > 1:
                try:
                    uploaded = int(float(metrics[1]))
                except ValueError:
                    pass
            if len(metrics) > 2:
                try:
                    speed = float(metrics[2])
                except ValueError:
                    pass
            if result.returncode == 0 and status in (200, 201):
                response = response_text.encode("utf-8")
                if len(response) > MAX_JSON_BYTES:
                    raise SyncError(
                        "Gitee upload response exceeded the size limit."
                    )
                try:
                    return json.loads(response.decode("utf-8"))
                except (UnicodeDecodeError, json.JSONDecodeError):
                    raise SyncError(
                        "Gitee returned invalid JSON after upload."
                    ) from None
            if status in (200, 201) and already_uploaded is not None:
                # The server confirmed the POST before the response failed.
                # Check the attachment without issuing another POST.
                if already_uploaded():
                    return None
            transient = status is None or status == 0 or status == 429 or status >= 500
            if transient and attempt < self._upload_retries:
                time.sleep(GITEE_UPLOAD_RETRY_BACKOFF_SECONDS * (attempt + 1))
                continue
            if (
                (status is None or status == 0 or status >= 500)
                and already_uploaded is not None
                and already_uploaded()
            ):
                return None
            parsed = urllib.parse.urlsplit(url)
            safe_url = f"{parsed.scheme}://{parsed.netloc}{parsed.path}"
            detail = f"HTTP {status}" if status is not None else "no HTTP status"
            if uploaded is not None:
                detail += (
                    f", uploaded {uploaded}/{file_path.stat().st_size} bytes"
                )
            if speed is not None:
                detail += f" at {speed:.0f} B/s"
            raise SyncError(f"Gitee upload failed for {safe_url} ({detail}).")
        raise SyncError("Gitee upload failed after retries.")

    def download(
        self,
        url: str,
        destination: Path,
        *,
        token: str = "",
        expected_size: int | None = None,
        expected_sha256: str | None = None,
    ) -> tuple[int, str]:
        request = urllib.request.Request(
            url,
            headers=self._headers(token),
        )
        destination.parent.mkdir(parents=True, exist_ok=True)
        try:
            with urllib.request.urlopen(request, timeout=120) as response:
                if response.status != 200:
                    raise safe_io_error(url, response.status)
                if urllib.parse.urlsplit(response.geturl()).scheme != "https":
                    raise SyncError("Download redirect downgraded from HTTPS.")
                digest = hashlib.sha256()
                received = 0
                declared = response.headers.get("Content-Length")
                if declared is not None and int(declared) > MAX_DOWNLOAD_BYTES:
                    raise SyncError("APK exceeded the download size limit.")
                with destination.open("wb") as output:
                    while True:
                        chunk = response.read(1024 * 1024)
                        if not chunk:
                            break
                        received += len(chunk)
                        if received > MAX_DOWNLOAD_BYTES:
                            raise SyncError("APK exceeded the download size limit.")
                        output.write(chunk)
                        digest.update(chunk)
        except urllib.error.HTTPError as error:
            destination.unlink(missing_ok=True)
            raise safe_io_error(url, error.code) from None
        except (urllib.error.URLError, TimeoutError):
            destination.unlink(missing_ok=True)
            raise safe_io_error(url) from None
        except Exception:
            destination.unlink(missing_ok=True)
            raise
        actual_hash = digest.hexdigest()
        if expected_size is not None and received != expected_size:
            destination.unlink(missing_ok=True)
            raise SyncError("Downloaded APK size did not match the release.")
        if expected_sha256 is not None and actual_hash != expected_sha256.lower():
            destination.unlink(missing_ok=True)
            raise SyncError("Downloaded APK SHA-256 did not match the release.")
        return received, actual_hash

    def public_json(self, url: str) -> dict[str, Any] | None:
        status, body, _ = self._request(
            "GET",
            url,
            max_bytes=64 * 1024,
            allow_not_found=True,
        )
        if status == 404:
            return None
        try:
            value = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise SyncError("Published update manifest was not valid JSON.")
        if not isinstance(value, dict):
            raise SyncError("Published update manifest was not a JSON object.")
        return value

    def public_text(
        self,
        url: str,
        *,
        token: str = "",
        max_bytes: int = 64 * 1024,
    ) -> str:
        status, body, _ = self._request(
            "GET",
            url,
            token=token,
            headers={"Accept": "text/plain, application/octet-stream"},
            max_bytes=max_bytes,
        )
        if status != 200:
            raise safe_io_error(url, status)
        try:
            return body.decode("utf-8")
        except UnicodeDecodeError:
            raise SyncError("Remote text response was not UTF-8.") from None


class GitHubReleaseSource:
    def __init__(
        self,
        client: HttpClient,
        *,
        repository: str = f"{GITHUB_OWNER}/{GITHUB_REPO}",
        work_dir: Path,
    ) -> None:
        self.client = client
        self.repository = repository
        self.work_dir = work_dir

    def metadata(self, tag: str | None) -> dict[str, Any]:
        if tag is None:
            values: list[dict[str, Any]] = []
            page = 1
            while True:
                response = self.client.github_json(
                    f"/repos/{self.repository}/releases"
                    f"?per_page=100&page={page}"
                )
                if not isinstance(response, list) or any(
                    not isinstance(item, dict) for item in response
                ):
                    raise SyncError("GitHub release list was invalid.")
                values.extend(response)
                if len(response) < 100:
                    break
                page += 1
            value = select_latest_stable_release(values)
        else:
            value = self.client.github_json(
                f"/repos/{self.repository}/releases/tags/"
                f"{urllib.parse.quote(tag, safe='')}"
            )
        if not isinstance(value, dict):
            raise SyncError("GitHub release metadata was invalid.")
        if value.get("draft") is not False or value.get("prerelease") is not False:
            raise SyncError("Only public non-draft stable releases may be mirrored.")
        return value

    def index_metadata(
        self,
        tag: str | None,
    ) -> tuple[ReleaseArtifact, dict[str, Any]]:
        """Read release identity and checksum metadata without APK bytes."""
        release = self.metadata(tag)
        release_tag = str(release.get("tag_name", ""))
        version_name = version_from_tag(release_tag)
        apk_name = f"chaoxing-journal-{version_name}.apk"
        assets = release.get("assets")
        if not isinstance(assets, list):
            raise SyncError("GitHub release assets were invalid.")
        apk_assets = [
            item
            for item in assets
            if isinstance(item, dict) and item.get("name") == apk_name
        ]
        checksum_assets = [
            item
            for item in assets
            if isinstance(item, dict) and item.get("name") == "SHA256SUMS.txt"
        ]
        if len(apk_assets) != 1 or len(checksum_assets) != 1:
            raise SyncError("GitHub release must contain one APK and SHA256SUMS.")
        apk_asset = apk_assets[0]
        checksum_asset = checksum_assets[0]
        digest_text = str(apk_asset.get("digest", ""))
        if not re.fullmatch(r"sha256:[0-9a-fA-F]{64}", digest_text):
            raise SyncError("GitHub APK digest was missing or invalid.")
        github_sha = digest_text[7:].lower()
        size = apk_asset.get("size")
        if not isinstance(size, int) or size <= 0 or size > MAX_DOWNLOAD_BYTES:
            raise SyncError("GitHub APK size was invalid.")
        apk_url = str(apk_asset.get("browser_download_url", ""))
        expected_apk_url = (
            f"https://github.com/{self.repository}/releases/download/"
            f"{release_tag}/{apk_name}"
        )
        if apk_url != expected_apk_url:
            raise SyncError("GitHub APK URL did not match the official release route.")
        checksum_url = str(checksum_asset.get("browser_download_url", ""))
        expected_checksum_url = (
            f"https://github.com/{self.repository}/releases/download/"
            f"{release_tag}/SHA256SUMS.txt"
        )
        if checksum_url != expected_checksum_url:
            raise SyncError(
                "GitHub checksum URL did not match the official release route."
            )
        checksum_text = self.client.public_text(
            checksum_url,
            token=self.client._github_token,
        )
        try:
            checksum = parse_checksum(checksum_text, apk_name)
        except ValueError as error:
            raise SyncError(str(error)) from None
        if checksum != github_sha:
            raise SyncError("SHA256SUMS did not match the GitHub asset digest.")
        version_code = self._version_code_for_tag(release_tag, version_name)
        artifact = ReleaseArtifact(
            tag=release_tag,
            version_name=version_name,
            version_code=version_code,
            apk_name=apk_name,
            size=size,
            sha256=github_sha,
            notes=str(release.get("body") or ""),
            github_release_url=str(release.get("html_url") or ""),
        )
        return artifact, release

    def _version_code_for_tag(self, tag: str, version_name: str) -> int:
        path = urllib.parse.quote(VERSION_FILE_PATH, safe="/")
        ref = urllib.parse.quote(tag, safe="")
        value = self.client.github_json(
            f"/repos/{self.repository}/contents/{path}?ref={ref}"
        )
        if not isinstance(value, dict):
            raise SyncError("GitHub version file metadata was invalid.")
        if value.get("encoding") != "base64" or not isinstance(
            value.get("content"), str
        ):
            raise SyncError("GitHub version file content was unavailable.")
        try:
            encoded = "".join(value["content"].split())
            decoded = base64.b64decode(encoded, validate=True)
            text = decoded.decode("utf-8")
        except (ValueError, UnicodeDecodeError):
            raise SyncError("GitHub version file content was invalid.") from None
        if len(decoded) > 64 * 1024:
            raise SyncError("GitHub version file exceeded the size limit.")
        match = re.search(
            r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$",
            text,
            flags=re.MULTILINE,
        )
        if match is None or match.group(1) != version_name:
            raise SyncError("GitHub version file did not match the release tag.")
        version_code = int(match.group(2))
        if version_code <= 0:
            raise SyncError("GitHub versionCode was invalid.")
        return version_code

    def download_and_verify(
        self,
        tag: str | None,
        *,
        aapt: Path,
        apksigner: Path,
        local_apk: Path | None = None,
    ) -> tuple[ReleaseArtifact, dict[str, Any]]:
        release = self.metadata(tag)
        release_tag = str(release.get("tag_name", ""))
        version_name = version_from_tag(release_tag)
        apk_name = f"chaoxing-journal-{version_name}.apk"
        assets = release.get("assets")
        if not isinstance(assets, list):
            raise SyncError("GitHub release assets were invalid.")
        apk_assets = [
            item
            for item in assets
            if isinstance(item, dict) and item.get("name") == apk_name
        ]
        checksum_assets = [
            item
            for item in assets
            if isinstance(item, dict) and item.get("name") == "SHA256SUMS.txt"
        ]
        if len(apk_assets) != 1 or len(checksum_assets) != 1:
            raise SyncError("GitHub release must contain one APK and SHA256SUMS.")
        apk_asset = apk_assets[0]
        checksum_asset = checksum_assets[0]
        digest_text = str(apk_asset.get("digest", ""))
        if not re.fullmatch(r"sha256:[0-9a-fA-F]{64}", digest_text):
            raise SyncError("GitHub APK digest was missing or invalid.")
        github_sha = digest_text[7:].lower()
        size = apk_asset.get("size")
        if not isinstance(size, int) or size <= 0 or size > MAX_DOWNLOAD_BYTES:
            raise SyncError("GitHub APK size was invalid.")
        apk_url = str(apk_asset.get("browser_download_url", ""))
        checksum_url = str(checksum_asset.get("browser_download_url", ""))
        expected_apk_url = (
            f"https://github.com/{self.repository}/releases/download/"
            f"{release_tag}/{apk_name}"
        )
        if apk_url != expected_apk_url:
            raise SyncError("GitHub APK URL did not match the official release route.")
        directory = self.work_dir / release_tag
        directory.mkdir(parents=True, exist_ok=True)
        apk_path = directory / apk_name
        checksum_path = directory / "SHA256SUMS.txt"
        if local_apk is not None:
            resolved_local = local_apk.resolve()
            if not resolved_local.is_file():
                raise SyncError("Local APK file did not exist.")
            if resolved_local.stat().st_size != size:
                raise SyncError("Local APK size did not match GitHub release asset.")
            if sha256_file(resolved_local) != github_sha:
                raise SyncError("Local APK SHA-256 did not match GitHub release asset.")
            if resolved_local != apk_path.resolve():
                shutil.copyfile(resolved_local, apk_path)
        else:
            self.client.download(
                apk_url,
                apk_path,
                token=self.client._github_token,
                expected_size=size,
                expected_sha256=github_sha,
            )
        self.client.download(
            checksum_url,
            checksum_path,
            token=self.client._github_token,
        )
        checksum = parse_checksum(
            checksum_path.read_text(encoding="utf-8"),
            apk_name,
        )
        if checksum != github_sha:
            raise SyncError("SHA256SUMS did not match the GitHub asset digest.")
        identity = inspect_apk(apk_path, aapt=aapt, apksigner=apksigner)
        if identity["versionName"] != version_name:
            raise SyncError("APK versionName did not match the GitHub release tag.")
        artifact = ReleaseArtifact(
            tag=release_tag,
            version_name=version_name,
            version_code=identity["versionCode"],
            apk_name=apk_name,
            size=size,
            sha256=github_sha,
            notes=str(release.get("body") or ""),
            github_release_url=str(release.get("html_url") or ""),
        )
        return artifact, release


class GiteeReleaseClient:
    def __init__(
        self,
        client: HttpClient,
        *,
        repository: str = f"{GITEE_OWNER}/{GITEE_REPO}",
    ) -> None:
        self.client = client
        self.repository = repository

    def verify_access(self) -> str:
        value = self.client.gitee_json("/user")
        if not isinstance(value, dict) or value.get("login") != GITEE_OWNER:
            raise SyncError("Gitee token does not belong to the repository owner.")
        return GITEE_OWNER

    def list_releases(self) -> list[GiteeRelease]:
        values: list[GiteeRelease] = []
        page = 1
        while True:
            response = self.client.gitee_json(
                f"/repos/{self.repository}/releases?per_page=100&page={page}"
            )
            if response is None:
                return values
            if not isinstance(response, list):
                raise SyncError("Gitee release list was invalid.")
            for item in response:
                if not isinstance(item, dict):
                    raise SyncError("Gitee release entry was invalid.")
                release_id = item.get("id")
                tag = item.get("tag_name")
                assets = item.get("assets")
                if not isinstance(release_id, int) or not isinstance(tag, str):
                    raise SyncError("Gitee release identity was invalid.")
                if assets is None:
                    assets = []
                if not isinstance(assets, list):
                    raise SyncError("Gitee release assets were invalid.")
                values.append(
                    GiteeRelease(
                        release_id=release_id,
                        tag=tag,
                        assets=tuple(
                            asset for asset in assets if isinstance(asset, dict)
                        ),
                        body=str(item.get("body") or ""),
                    )
                )
            if len(response) < 100:
                break
            page += 1
        return values

    def find_release(self, tag: str) -> GiteeRelease | None:
        return next((item for item in self.list_releases() if item.tag == tag), None)

    def create_release(self, artifact: ReleaseArtifact) -> GiteeRelease:
        value = self.client.gitee_json(
            f"/repos/{self.repository}/releases",
            method="POST",
            payload={
                "tag_name": artifact.tag,
                "name": f"学习通课业手记 {artifact.version_name} ({artifact.version_code})",
                "body": artifact.notes,
                "target_commitish": "master",
                "prerelease": False,
            },
        )
        if not isinstance(value, dict) or not isinstance(value.get("id"), int):
            raise SyncError("Gitee did not return a valid release identity.")
        return GiteeRelease(
            release_id=value["id"],
            tag=artifact.tag,
            assets=(),
        )

    def upload_apk(
        self, release: GiteeRelease, apk_path: Path
    ) -> GiteeRelease | None:
        recovered: GiteeRelease | None = None

        def already_uploaded() -> bool:
            nonlocal recovered
            current = self.find_release(release.tag)
            if current is None:
                return False
            if current.release_id != release.release_id:
                raise SyncError(
                    f"Gitee release {release.tag} changed before upload retry."
                )
            if any(asset.get("name") == apk_path.name for asset in current.assets):
                recovered = current
            return recovered is not None

        value = self.client.gitee_upload(
            f"/repos/{self.repository}/releases/{release.release_id}/attach_files",
            file_path=apk_path,
            already_uploaded=already_uploaded,
        )
        if recovered is not None:
            return recovered
        if not isinstance(value, (dict, list)):
            raise SyncError("Gitee did not return an upload result.")
        return None

    def delete_release(self, release: GiteeRelease) -> None:
        self.client.gitee_json(
            f"/repos/{self.repository}/releases/{release.release_id}",
            method="DELETE",
        )


def inspect_apk(apk_path: Path, *, aapt: Path, apksigner: Path) -> dict[str, Any]:
    if not apk_path.is_file() or apk_path.suffix.lower() != ".apk":
        raise SyncError("APK path was invalid.")
    with zipfile.ZipFile(apk_path) as archive:
        if archive.testzip() is not None:
            raise SyncError("APK ZIP CRC validation failed.")
    result = subprocess.run(
        [str(aapt), "dump", "badging", str(apk_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
        check=False,
    )
    if result.returncode != 0:
        raise SyncError("aapt rejected the APK.")
    identity = re.search(
        r"package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'",
        result.stdout,
    )
    if identity is None:
        raise SyncError("APK identity could not be parsed.")
    app_id, version_code_text, version_name = identity.groups()
    try:
        version_code = int(version_code_text)
    except ValueError:
        raise SyncError("APK versionCode was invalid.") from None
    if app_id != APPLICATION_ID or version_code <= 0:
        raise SyncError("APK applicationId or versionCode was invalid.")
    signature = subprocess.run(
        [str(apksigner), "verify", "--verbose", "--print-certs", str(apk_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=60,
        check=False,
    )
    if signature.returncode != 0:
        raise SyncError("APK signature verification failed.")
    signature_output = f"{signature.stdout}\n{signature.stderr}"
    certificate = re.search(
        r"Signer #1 certificate SHA-256 digest:\s*([0-9a-fA-F:]+)",
        signature_output,
    )
    if (
        certificate is None
        or certificate.group(1).replace(":", "").lower() != SIGNER_SHA256
    ):
        raise SyncError("APK signer did not match the registered certificate.")
    return {
        "applicationId": app_id,
        "versionCode": version_code,
        "versionName": version_name,
    }


def find_android_tool(name: str) -> Path:
    sdk = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
    if not sdk:
        raise SyncError("ANDROID_HOME or ANDROID_SDK_ROOT is required.")
    root = Path(sdk) / "build-tools"
    if not root.is_dir():
        raise SyncError("Android build-tools were missing.")
    candidates: list[tuple[tuple[int, ...], Path]] = []
    for directory in root.iterdir():
        match = re.fullmatch(r"(\d+(?:\.\d+)+)", directory.name)
        if match is None or not directory.is_dir():
            continue
        executable = directory / (f"{name}.exe" if os.name == "nt" else name)
        if not executable.exists() and os.name == "nt":
            executable = directory / f"{name}.bat"
        if executable.is_file():
            candidates.append(
                (tuple(int(part) for part in match.group(1).split(".")), executable)
            )
    if not candidates:
        raise SyncError(f"Android tool {name} was not found.")
    return max(candidates, key=lambda item: item[0])[1]


def _run_manifest_script(arguments: list[str], *, work_dir: Path) -> dict[str, Any]:
    powershell = shutil.which("pwsh") or shutil.which("powershell")
    if powershell is None:
        raise SyncError("PowerShell is required to generate update manifests.")
    command = [
        powershell,
        "-NoProfile",
        "-ExecutionPolicy",
        "Bypass",
        "-File",
        str(Path(__file__).with_name("update-manifest.ps1")),
        *arguments,
    ]
    result = subprocess.run(
        command,
        cwd=work_dir,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=180,
        check=False,
    )
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().splitlines()
        message = detail[-1] if detail else "unknown PowerShell error"
        raise SyncError(f"Manifest generation failed: {message}")
    output = result.stdout.strip().splitlines()
    if not output or not output[-1].startswith("apk sha256"):
        raise SyncError("Manifest generator returned an unexpected result.")
    output_path = Path(arguments[arguments.index("-OutPath") + 1])
    try:
        value = json.loads(output_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        raise SyncError("Generated manifest was unreadable.") from None
    if not isinstance(value, dict):
        raise SyncError("Generated manifest was not a JSON object.")
    return value


def generate_manifest(
    artifact: ReleaseArtifact,
    *,
    channel: str,
    apk_path: Path,
    output_path: Path,
    evidence_path: Path | None,
    previous: ReleaseArtifact | None,
    aapt: Path,
    apksigner: Path,
    work_dir: Path,
    gitee_repository: str,
    github_repository: str,
) -> dict[str, Any]:
    arguments = [
        "-ApkPath",
        str(apk_path),
        "-VersionName",
        artifact.version_name,
        "-VersionCode",
        str(artifact.version_code),
        "-Channel",
        channel,
        "-ApkUrl",
        canonical_gitee_apk_url(gitee_repository, artifact),
        "-BackupApkUrl",
        canonical_github_apk_url(github_repository, artifact),
        "-Notes",
        artifact.notes,
        "-OutPath",
        str(output_path),
        "-AaptPath",
        str(aapt),
        "-ApkSignerPath",
        str(apksigner),
    ]
    if channel == "stable" and previous is None:
        if evidence_path is None:
            raise SyncError("Stable baseline requires GitHub release evidence.")
        arguments.extend(
            [
                "-InitializeStableBaseline",
                "-VerifiedReleaseEvidencePath",
                str(evidence_path),
                "-StableEntryPath",
                str(output_path),
            ]
        )
    else:
        if previous is None:
            raise SyncError("Previous release is required.")
        arguments.extend(
            [
                "-PreviousVersionName",
                previous.version_name,
                "-PreviousVersionCode",
                str(previous.version_code),
            ]
        )
        if (
            channel == "stable"
            and version_tuple(artifact.version_name)[:2]
            == version_tuple(previous.version_name)[:2]
        ):
            arguments.append("-AllowHotfix")
    return _run_manifest_script(arguments, work_dir=work_dir)


def manifest_artifact(
    value: dict[str, Any],
) -> ReleaseArtifact:
    try:
        version_name = str(value["versionName"])
        version_tuple(version_name)
        version_code = int(value["versionCode"])
        apk_url = str(value["apkUrl"])
        size = int(value["size"])
        sha = str(value["sha256"]).lower()
    except (KeyError, TypeError, ValueError):
        raise SyncError("Existing Gitee manifest was invalid.") from None
    filename = Path(urllib.parse.urlsplit(apk_url).path).name
    if (
        not filename
        or size <= 0
        or not re.fullmatch(r"[0-9a-f]{64}", sha)
    ):
        raise SyncError("Existing Gitee manifest values were invalid.")
    return ReleaseArtifact(
        tag=f"v{version_name}",
        version_name=version_name,
        version_code=version_code,
        apk_name=filename,
        size=size,
        sha256=sha,
        notes=str(value.get("notes") or ""),
        github_release_url="",
    )


def read_public_manifests(
    client: HttpClient,
) -> tuple[dict[str, Any] | None, dict[str, Any] | None]:
    stable = client.public_json(f"{GITEE_RAW_BASE}/update-stable.json")
    manual = client.public_json(f"{GITEE_RAW_BASE}/update-manual.json")
    return stable, manual


def manifest_has_verified_gitee_mirror(
    value: dict[str, Any] | None,
    release: ReleaseArtifact,
    *,
    gitee_repository: str,
    github_repository: str,
) -> bool:
    if value is None:
        return False
    try:
        return (
            value.get("versionName") == release.version_name
            and value.get("versionCode") == release.version_code
            and value.get("applicationId") == APPLICATION_ID
            and value.get("size") == release.size
            and str(value.get("sha256", "")).lower() == release.sha256
            and value.get("apkUrl")
            == canonical_gitee_apk_url(gitee_repository, release)
            and value.get("backupApkUrl")
            == canonical_github_apk_url(github_repository, release)
        )
    except (AttributeError, TypeError, ValueError):
        return False


def build_index_manifest(
    release: ReleaseArtifact,
    *,
    existing_manifests: Iterable[dict[str, Any] | None],
    gitee_repository: str,
    github_repository: str,
) -> dict[str, Any]:
    gitee_verified = any(
        manifest_has_verified_gitee_mirror(
            value,
            release,
            gitee_repository=gitee_repository,
            github_repository=github_repository,
        )
        for value in existing_manifests
    )
    return build_manifest(
        release,
        gitee_repository=gitee_repository,
        github_repository=github_repository,
        gitee_verified=gitee_verified,
    )


def _askpass_script(directory: Path) -> Path:
    helper = directory / "gitee-askpass-helper.py"
    helper.write_text(
        "import os\n"
        "import re\n"
        "import sys\n\n"
        'prompt = sys.argv[1] if len(sys.argv) > 1 else ""\n'
        'pattern = r"^(Username|Password)\\s+for\\s+\'https://(?:[^\'@/\\s]+@)?gitee\\.com(?:/[^\']*)?\'"\n'
        "match = re.search(pattern, prompt, flags=re.IGNORECASE)\n"
        "if match is None:\n"
        "    sys.exit(1)\n"
        'key = "GITEE_USERNAME" if match.group(1).lower() == "username" else "GITEE_TOKEN"\n'
        'sys.stdout.write(os.environ.get(key, "") + "\\n")\n',
        encoding="utf-8",
        newline="\n",
    )
    if os.name == "nt":
        path = directory / "gitee-askpass.cmd"
        path.write_text(
            '@"%GITEE_PYTHON%" "%~dp0gitee-askpass-helper.py" %*\r\n',
            encoding="utf-8",
            newline="",
        )
        return path
    path = directory / "gitee-askpass.sh"
    path.write_text(
        "#!/bin/sh\n"
        'exec "${GITEE_PYTHON:-python3}" "$(dirname "$0")/gitee-askpass-helper.py" "$@"\n',
        encoding="utf-8",
        newline="\n",
    )
    path.chmod(path.stat().st_mode | stat.S_IXUSR)
    return path


def _git_subcommand(arguments: list[str]) -> str:
    skip_next = False
    for arg in arguments:
        if skip_next:
            skip_next = False
            continue
        if arg == "-c":
            skip_next = True
            continue
        if not arg.startswith("-"):
            return arg
    return arguments[0] if arguments else "git"


def _git(
    arguments: list[str],
    *,
    cwd: Path,
    env: dict[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(
        ["git", *arguments],
        cwd=cwd,
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=180,
        check=False,
    )
    if result.returncode != 0:
        raise SyncError(f"Git command failed: git {_git_subcommand(arguments)}.")
    return result


def publish_manifests(
    *,
    work_dir: Path,
    stable_manifest: dict[str, Any],
    manual_manifest: dict[str, Any],
    repository: str,
    token: str,
) -> bool:
    checkout = work_dir / "gitee-repository"
    if checkout.exists():
        raise SyncError("Gitee checkout directory already exists.")
    repo_url = f"https://gitee.com/{repository}.git"
    non_interactive_env = os.environ.copy()
    non_interactive_env.update(
        {
            "GIT_TERMINAL_PROMPT": "0",
            "GCM_INTERACTIVE": "never",
        }
    )
    _git(
        ["-c", "credential.helper=", "clone", "--depth", "1", repo_url, str(checkout)],
        cwd=work_dir,
        env=non_interactive_env,
    )
    stable_text = json.dumps(stable_manifest, ensure_ascii=False, separators=(",", ":"))
    manual_text = json.dumps(manual_manifest, ensure_ascii=False, separators=(",", ":"))
    (checkout / "update-stable.json").write_text(stable_text, encoding="utf-8")
    (checkout / "update-manual.json").write_text(manual_text, encoding="utf-8")
    (checkout / "README.md").write_text(
        render_readme(stable_manifest, manual_manifest),
        encoding="utf-8",
    )
    _git(["config", "user.name", "chaoxing-journal-sync"], cwd=checkout)
    _git(
        ["config", "user.email", "chaoxing-journal-sync@users.noreply.github.com"],
        cwd=checkout,
    )
    _git(
        [
            "add",
            "--",
            "README.md",
            "update-stable.json",
            "update-manual.json",
        ],
        cwd=checkout,
    )
    diff = subprocess.run(
        ["git", "diff", "--cached", "--quiet"],
        cwd=checkout,
        capture_output=True,
        timeout=60,
        check=False,
    )
    if diff.returncode == 0:
        return False
    if diff.returncode != 1:
        raise SyncError("Could not inspect pending Gitee manifest changes.")
    _git(["commit", "-m", "chore: sync update manifests"], cwd=checkout)
    askpass = _askpass_script(work_dir)
    env = non_interactive_env.copy()
    env.update(
        {
            "GIT_ASKPASS": str(askpass),
            "GITEE_PYTHON": sys.executable,
            "GITEE_USERNAME": GITEE_OWNER,
            "GITEE_TOKEN": token,
        }
    )
    _git(
        ["-c", "credential.helper=", "push", "origin", "HEAD:master"],
        cwd=checkout,
        env=env,
    )
    return True


def render_readme(
    stable_manifest: dict[str, Any],
    manual_manifest: dict[str, Any],
) -> str:
    stable = stable_manifest["versionName"]
    manual = manual_manifest["versionName"]
    return f"""# 学习通课业手记国内更新

本仓库公开学习通课业手记的国内更新清单和经过校验的 Android 安装包。

- stable：`{stable}`，供客户端启动时读取。
- manual：`{manual}`，指向最新正式发布。
- 最多保留 3 个 APK Release；更早版本请前往 GitHub Releases。
- GitHub 是每次正式发布的必发源和备用下载源，Gitee 是国内直连主链镜像。

固定清单：

- {GITEE_RAW_BASE}/update-stable.json
- {GITEE_RAW_BASE}/update-manual.json

维护流程由 `arrry-07/chaoxing-journal` 的 GitHub Actions 自动执行两步渐进同步：
每次正式发布先将 stable 和 manual 推进到最新正式版，随后将经大小、SHA-256、包名、
版本与原签名核验的正式 APK 镜像至 Gitee Release，并经公网匿名完整回下载校验后
将两份清单切换为 Gitee 国内主链 + GitHub 备用链。
"""


def _download_public_apk(
    client: HttpClient,
    artifact: ReleaseArtifact,
    *,
    work_dir: Path,
) -> None:
    url = canonical_gitee_apk_url(f"{GITEE_OWNER}/{GITEE_REPO}", artifact)
    target = work_dir / "gitee-download" / artifact.apk_name
    client.download(
        url,
        target,
        expected_size=artifact.size,
        expected_sha256=artifact.sha256,
    )


def _same_release_identity(
    left: ReleaseArtifact | None,
    right: ReleaseArtifact | None,
) -> bool:
    if left is None or right is None:
        return False
    return (
        left.tag == right.tag
        and left.version_name == right.version_name
        and left.version_code == right.version_code
        and left.apk_name == right.apk_name
        and left.size == right.size
        and left.sha256 == right.sha256
    )


def verify_gitee_release(
    gitee: GiteeReleaseClient,
    client: HttpClient,
    artifact: ReleaseArtifact,
    *,
    full_download: bool,
    work_dir: Path,
    upload_missing: bool = False,
    apk_path: Path | None = None,
) -> GiteeRelease:
    release = gitee.find_release(artifact.tag)
    uploaded_now = False
    if release is None:
        if not upload_missing:
            raise SyncError(
                f"Gitee release {artifact.tag} must be created and uploaded "
                "in the Gitee web backend before synchronization."
            )
        if apk_path is None or not apk_path.is_file():
            raise SyncError(
                f"Verified APK for {artifact.tag} is required before uploading to Gitee."
            )
        created = gitee.create_release(artifact)
        recovered = gitee.upload_apk(created, apk_path)
        uploaded_now = True
        refreshed = recovered or gitee.find_release(artifact.tag)
        if refreshed is not None and any(
            isinstance(a.get("name"), str) and a["name"] == artifact.apk_name
            for a in refreshed.assets
        ):
            release = refreshed
        else:
            release = GiteeRelease(
                release_id=created.release_id,
                tag=created.tag,
                assets=({"name": artifact.apk_name},),
                body=(refreshed.body if refreshed and refreshed.body else artifact.notes),
            )
    apk_assets = [
        asset
        for asset in release.assets
        if isinstance(asset.get("name"), str)
        and str(asset["name"]).endswith(".apk")
    ]
    if len(apk_assets) > 1:
        raise SyncError("Gitee release contained multiple APK assets.")
    if len(apk_assets) == 0 and upload_missing and not uploaded_now:
        if apk_path is None or not apk_path.is_file():
            raise SyncError(
                f"Verified APK for {artifact.tag} is required before uploading to Gitee."
            )
        recovered = gitee.upload_apk(release, apk_path)
        uploaded_now = True
        refreshed = recovered or gitee.find_release(artifact.tag)
        if refreshed is not None and any(
            isinstance(a.get("name"), str) and a["name"] == artifact.apk_name
            for a in refreshed.assets
        ):
            release = refreshed
        else:
            release = GiteeRelease(
                release_id=release.release_id,
                tag=release.tag,
                assets=({"name": artifact.apk_name},),
                body=release.body or artifact.notes,
            )
        apk_assets = [
            asset
            for asset in release.assets
            if isinstance(asset.get("name"), str)
            and str(asset["name"]).endswith(".apk")
        ]
    if len(apk_assets) != 1 or apk_assets[0].get("name") != artifact.apk_name:
        raise SyncError("Gitee release APK identity did not match.")
    if full_download or uploaded_now:
        _download_public_apk(client, artifact, work_dir=work_dir)
    return release


def with_gitee_release_notes(
    artifact: ReleaseArtifact,
    release: GiteeRelease,
) -> ReleaseArtifact:
    notes = release.body.strip()
    if not notes:
        return artifact
    return replace(artifact, notes=notes)


def verify_gitee_artifacts(
    gitee: GiteeReleaseClient,
    client: HttpClient,
    artifacts: Iterable[ReleaseArtifact],
    *,
    latest_tag: str,
    work_dir: Path,
    upload_missing: bool = False,
    full_download_tags: Iterable[str] | None = None,
) -> dict[str, GiteeRelease]:
    unique = {artifact.tag: artifact for artifact in artifacts}
    if latest_tag not in unique:
        raise SyncError("Latest release was missing from Gitee verification.")
    download_set = {latest_tag}
    if full_download_tags is not None:
        download_set.update(full_download_tags)
    verified: dict[str, GiteeRelease] = {}
    for artifact in unique.values():
        candidate_apk = work_dir / artifact.tag / artifact.apk_name
        verified[artifact.tag] = verify_gitee_release(
            gitee,
            client,
            artifact,
            full_download=artifact.tag in download_set,
            work_dir=work_dir,
            upload_missing=upload_missing,
            apk_path=candidate_apk if candidate_apk.is_file() else None,
        )
    return verified


def verify_published_manifests(
    client: HttpClient,
    *,
    expected_stable: dict[str, Any],
    expected_manual: dict[str, Any],
    timeout_seconds: int = 300,
) -> None:
    deadline = time.monotonic() + timeout_seconds
    while True:
        cache_bust = secrets.token_hex(8)
        stable = client.public_json(
            f"{GITEE_RAW_BASE}/update-stable.json?sync={cache_bust}"
        )
        manual = client.public_json(
            f"{GITEE_RAW_BASE}/update-manual.json?sync={cache_bust}"
        )
        if stable == expected_stable and manual == expected_manual:
            return
        if time.monotonic() >= deadline:
            raise SyncError("Published Gitee manifests did not match after push.")
        time.sleep(10)


def prune_gitee_releases(
    gitee: GiteeReleaseClient,
    *,
    stable_tag: str,
    manual_tag: str,
    limit: int,
    require_stable: bool = True,
) -> list[str]:
    releases = gitee.list_releases()
    managed = [
        release
        for release in releases
        if is_managed_tag(release.tag)
        and any(
            isinstance(asset.get("name"), str)
            and str(asset["name"]).endswith(".apk")
            for asset in release.assets
        )
    ]
    tags = [release.tag for release in managed]
    effective_stable_tag = (
        stable_tag if (require_stable or stable_tag in tags) else manual_tag
    )
    keep = select_retained_tags(
        tags,
        stable_tag=effective_stable_tag,
        manual_tag=manual_tag,
        limit=limit,
    )
    deleted: list[str] = []
    for release in managed:
        if release.tag in keep:
            continue
        gitee.delete_release(release)
        deleted.append(release.tag)
    return deleted


def _evidence(
    release: dict[str, Any],
    artifact: ReleaseArtifact,
    *,
    repository: str,
) -> dict[str, Any]:
    source = (
        f"https://api.github.com/repos/{repository}/releases/tags/"
        f"{urllib.parse.quote(artifact.tag, safe='')}"
    )
    return {
        "verified": True,
        "verifiedAtUtc": datetime.now(timezone.utc).isoformat(),
        "sourceUrl": source,
        "versionCode": artifact.version_code,
        "release": release,
    }


def synchronize_index(
    args: argparse.Namespace,
    *,
    client: HttpClient,
    github: GitHubReleaseSource,
    work_dir: Path,
    current_stable_json: dict[str, Any] | None,
    current_manual_json: dict[str, Any] | None,
    tags: list[str],
) -> int:
    if len(tags) > 1:
        raise SyncError("Index mode accepts at most one release tag.")
    current_stable = (
        manifest_artifact(current_stable_json)
        if current_stable_json is not None
        else None
    )
    if current_stable is None:
        raise SyncError("Stable manifest is missing; initialize it before indexing.")
    current_manual = (
        manifest_artifact(current_manual_json)
        if current_manual_json is not None
        else None
    )
    candidate, _ = github.index_metadata(tags[0] if tags else None)
    target_manual = choose_effective_manual_release(current_manual, [candidate])
    if target_manual is candidate:
        baseline = current_manual or current_stable
        if candidate.version_code <= baseline.version_code:
            raise SyncError(
                "Indexed manual versionCode did not advance the current release."
            )
    if current_manual is not None and target_manual is current_manual:
        if current_manual_json is None:
            raise SyncError("Current manual manifest is missing.")
        manual_manifest = current_manual_json
    else:
        manual_manifest = build_index_manifest(
            target_manual,
            existing_manifests=(current_stable_json, current_manual_json),
            gitee_repository=args.gitee_repository,
            github_repository=args.github_repository,
        )
        assert manual_manifest is not None
    target_stable = choose_stable_release(
        current_stable,
        target_manual,
        promote_stable=getattr(args, "promote_stable", False),
    )
    if target_stable is current_stable:
        if current_stable_json is None:
            raise SyncError("Current stable manifest is missing.")
        stable_manifest = current_stable_json
    else:
        if target_stable.version_code <= current_stable.version_code:
            raise SyncError(
                "Indexed stable versionCode did not advance the current release."
            )
        stable_manifest = build_index_manifest(
            target_stable,
            existing_manifests=(current_stable_json, current_manual_json),
            gitee_repository=args.gitee_repository,
            github_repository=args.github_repository,
        )
        assert stable_manifest is not None
    if args.dry_run:
        print(
            json.dumps(
                {
                    "mode": "index",
                    "stable": stable_manifest["versionName"],
                    "manual": manual_manifest["versionName"],
                    "manualPrimary": (
                        "gitee"
                        if manual_manifest.get("backupApkUrl")
                        else "github"
                    ),
                },
                ensure_ascii=False,
            )
        )
        return 0
    changed = publish_manifests(
        work_dir=work_dir,
        stable_manifest=stable_manifest,
        manual_manifest=manual_manifest,
        repository=args.gitee_repository,
        token=os.environ.get("GITEE_TOKEN", ""),
    )
    verify_published_manifests(
        client,
        expected_stable=stable_manifest,
        expected_manual=manual_manifest,
    )
    print(
        json.dumps(
            {
                "mode": "index",
                "changed": changed,
                "stable": stable_manifest["versionName"],
                "manual": manual_manifest["versionName"],
                "deleted": [],
            },
            ensure_ascii=False,
        )
    )
    return 0


def synchronize(args: argparse.Namespace) -> int:
    if args.retention < 3 or args.retention > 5:
        raise SyncError("Retention must be between 3 and 5.")
    upload_timeout = getattr(args, "upload_timeout", GITEE_UPLOAD_TIMEOUT_SECONDS)
    upload_retries = getattr(args, "upload_retries", GITEE_UPLOAD_RETRIES)
    upload_speed_limit = getattr(
        args, "upload_speed_limit", GITEE_UPLOAD_SPEED_LIMIT_BYTES
    )
    upload_speed_time = getattr(
        args, "upload_speed_time", GITEE_UPLOAD_SPEED_TIME_SECONDS
    )
    if upload_timeout < 30:
        raise SyncError("Upload timeout must be at least 30 seconds.")
    if upload_retries < 0 or upload_retries > 5:
        raise SyncError("Upload retries must be between 0 and 5.")
    if upload_speed_limit < 0:
        raise SyncError("Upload speed limit must be non-negative.")
    if upload_speed_time < 10:
        raise SyncError("Upload speed time must be at least 10 seconds.")
    github_token = os.environ.get("GITHUB_TOKEN", "")
    gitee_token = os.environ.get("GITEE_TOKEN", "")
    if not gitee_token and not args.dry_run:
        raise SyncError("GITEE_TOKEN is required.")
    work_dir = Path(args.work_dir).resolve() if args.work_dir else Path(
        tempfile.mkdtemp(prefix="journal-gitee-")
    )
    work_dir.mkdir(parents=True, exist_ok=True)
    client = HttpClient(
        github_token=github_token,
        gitee_token=gitee_token,
        upload_timeout=upload_timeout,
        upload_retries=upload_retries,
        upload_speed_limit=upload_speed_limit,
        upload_speed_time=upload_speed_time,
    )
    github = GitHubReleaseSource(
        client,
        repository=args.github_repository,
        work_dir=work_dir,
    )
    gitee = GiteeReleaseClient(client, repository=args.gitee_repository)
    if not args.dry_run:
        gitee.verify_access()
    current_stable_json, current_manual_json = read_public_manifests(client)
    seed_tags = parse_tags(args.tags)
    if args.mode == "seed" and not seed_tags:
        raise SyncError("Seed mode requires comma-separated tags.")
    tags: list[str | None]
    if args.mode == "index":
        tags = list(seed_tags)
    elif args.mode == "seed":
        tags = list(seed_tags)
    else:
        tags = [None]
    if args.mode == "index":
        if getattr(args, "local_apk", "") or getattr(args, "upload_missing", False):
            raise SyncError(
                "--local-apk and --upload-missing require --mode latest or --mode seed."
            )
        return synchronize_index(
            args,
            client=client,
            github=github,
            work_dir=work_dir,
            current_stable_json=current_stable_json,
            current_manual_json=current_manual_json,
            tags=seed_tags,
        )
    local_apk_arg = getattr(args, "local_apk", "")
    local_apk_path = Path(local_apk_arg).resolve() if local_apk_arg else None
    if local_apk_path is not None and len(tags) != 1:
        raise SyncError("--local-apk can only be used with a single release tag.")
    aapt = Path(args.aapt) if args.aapt else find_android_tool("aapt")
    apksigner = Path(args.apksigner) if args.apksigner else find_android_tool(
        "apksigner"
    )
    artifacts: list[ReleaseArtifact] = []
    raw_releases: dict[str, dict[str, Any]] = {}
    for tag in tags:
        download_kwargs: dict[str, Any] = {
            "aapt": aapt,
            "apksigner": apksigner,
        }
        if local_apk_path is not None:
            download_kwargs["local_apk"] = local_apk_path
        artifact, raw_release = github.download_and_verify(
            tag,
            **download_kwargs,
        )
        artifacts.append(artifact)
        raw_releases[artifact.tag] = raw_release
    current_stable = (
        manifest_artifact(current_stable_json)
        if current_stable_json is not None
        else None
    )
    current_manual = (
        manifest_artifact(current_manual_json)
        if current_manual_json is not None
        else None
    )
    target_manual = choose_effective_manual_release(
        current_manual,
        artifacts,
    )
    if current_stable is None and args.mode == "seed":
        current_stable = min(artifacts, key=_release_key)
    if current_stable is None:
        raise SyncError("Stable manifest is missing; seed must run first.")
    target_stable = choose_stable_release(
        current_stable,
        target_manual,
        promote_stable=getattr(args, "promote_stable", False),
    )
    if args.dry_run:
        print(
            json.dumps(
                {
                    "mode": args.mode,
                    "stable": target_stable.version_name,
                    "manual": target_manual.version_name,
                    "retention": args.retention,
                },
                ensure_ascii=False,
            )
        )
        return 0

    if (
        (current_stable_json is None or target_stable != current_stable)
        and target_stable.tag not in raw_releases
    ):
        fetched_stable, raw_stable = github.download_and_verify(
            target_stable.tag,
            aapt=aapt,
            apksigner=apksigner,
        )
        target_stable = fetched_stable
        if target_manual.tag == fetched_stable.tag:
            target_manual = fetched_stable
        raw_releases[fetched_stable.tag] = raw_stable

    stable_is_mirrored = manifest_has_verified_gitee_mirror(
        current_stable_json,
        target_stable,
        gitee_repository=args.gitee_repository,
        github_repository=args.github_repository,
    )
    stable_needs_mirror_publish = (
        current_stable_json is None
        or not _same_release_identity(target_stable, current_stable)
        or (not stable_is_mirrored and target_stable.tag == target_manual.tag)
    )
    verification_artifacts = {
        artifact.tag: artifact for artifact in artifacts
    }
    if stable_needs_mirror_publish or stable_is_mirrored:
        verification_artifacts[target_stable.tag] = target_stable
    verification_artifacts[target_manual.tag] = target_manual
    upload_missing = getattr(args, "upload_missing", False)
    full_download_tags = {target_manual.tag}
    if stable_needs_mirror_publish:
        full_download_tags.add(target_stable.tag)
    verified_releases = verify_gitee_artifacts(
        gitee,
        client,
        verification_artifacts.values(),
        latest_tag=target_manual.tag,
        work_dir=work_dir,
        upload_missing=upload_missing,
        full_download_tags=full_download_tags,
    )
    target_manual = with_gitee_release_notes(
        target_manual,
        verified_releases[target_manual.tag],
    )

    generated_dir = work_dir / "manifests"
    generated_dir.mkdir(parents=True, exist_ok=True)
    stable_output = generated_dir / "update-stable.json"
    manual_output = generated_dir / "update-manual.json"
    if current_stable_json is None or not _same_release_identity(
        target_stable, current_stable
    ):
        raw = raw_releases[target_stable.tag]
        evidence_path = generated_dir / "stable-evidence.json"
        evidence_path.write_text(
            json.dumps(
                _evidence(raw, target_stable, repository=args.github_repository),
                ensure_ascii=False,
            ),
            encoding="utf-8",
        )
        stable_manifest = generate_manifest(
            target_stable,
            channel="stable",
            apk_path=work_dir / target_stable.tag / target_stable.apk_name,
            output_path=stable_output,
            evidence_path=evidence_path,
            previous=None if current_stable_json is None else current_stable,
            aapt=aapt,
            apksigner=apksigner,
            work_dir=work_dir,
            gitee_repository=args.gitee_repository,
            github_repository=args.github_repository,
        )
    elif not stable_is_mirrored and target_stable.tag == target_manual.tag:
        # A GitHub-backed stable entry may be switched to a fully verified
        # same-version Gitee mirror. The manifest generator correctly requires
        # a newer stable version for normal generation, so this narrow refresh
        # uses the already verified manual identity and download bytes.
        stable_manifest = build_manifest(
            target_manual,
            gitee_repository=args.gitee_repository,
            github_repository=args.github_repository,
            gitee_verified=True,
        )
    else:
        stable_manifest = current_stable_json

    manual_is_mirrored = manifest_has_verified_gitee_mirror(
        current_manual_json,
        target_manual,
        gitee_repository=args.gitee_repository,
        github_repository=args.github_repository,
    )
    if (
        current_manual_json is not None
        and current_manual is not None
        and _same_release_identity(target_manual, current_manual)
    ):
        if manual_is_mirrored and target_manual.notes == current_manual.notes:
            manual_manifest = current_manual_json
        else:
            # The latest manual APK has just passed the anonymous Gitee
            # redownload/hash checks. Same-version URL or notes refresh must
            # not ask the normal generator for a strictly older previous release.
            manual_manifest = build_manifest(
                target_manual,
                gitee_repository=args.gitee_repository,
                github_repository=args.github_repository,
                gitee_verified=True,
            )
    else:
        previous = choose_previous_manual(
            target_manual,
            current_manual=current_manual,
            artifacts=artifacts,
            current_stable=current_stable,
        )
        manual_manifest = generate_manifest(
            target_manual,
            channel="manual",
            apk_path=work_dir / target_manual.tag / target_manual.apk_name,
            output_path=manual_output,
            evidence_path=None,
            previous=previous,
            aapt=aapt,
            apksigner=apksigner,
            work_dir=work_dir,
            gitee_repository=args.gitee_repository,
            github_repository=args.github_repository,
        )
    changed = publish_manifests(
        work_dir=work_dir,
        stable_manifest=stable_manifest,
        manual_manifest=manual_manifest,
        repository=args.gitee_repository,
        token=gitee_token,
    )
    verify_published_manifests(
        client,
        expected_stable=stable_manifest,
        expected_manual=manual_manifest,
    )
    stable_tag = f"v{stable_manifest['versionName']}"
    manual_tag = f"v{manual_manifest['versionName']}"
    stable_requires_gitee = manifest_has_verified_gitee_mirror(
        stable_manifest,
        target_stable,
        gitee_repository=args.gitee_repository,
        github_repository=args.github_repository,
    )
    deleted = prune_gitee_releases(
        gitee,
        stable_tag=stable_tag,
        manual_tag=manual_tag,
        limit=args.retention,
        require_stable=stable_requires_gitee,
    )
    print(
        json.dumps(
            {
                "changed": changed,
                "stable": stable_manifest["versionName"],
                "manual": manual_manifest["versionName"],
                "deleted": deleted,
            },
            ensure_ascii=False,
        )
    )
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--mode",
        choices=("index", "latest", "seed"),
        default="index",
    )
    parser.add_argument("--tags", default="")
    parser.add_argument("--retention", type=int, default=3)
    parser.add_argument("--work-dir", default="")
    parser.add_argument("--github-repository", default=f"{GITHUB_OWNER}/{GITHUB_REPO}")
    parser.add_argument("--gitee-repository", default=f"{GITEE_OWNER}/{GITEE_REPO}")
    parser.add_argument("--aapt", default="")
    parser.add_argument("--apksigner", default="")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--promote-stable",
        action="store_true",
        help="Advance the stable index alongside manual, as in automatic release sync.",
    )
    parser.add_argument("--upload-missing", action="store_true")
    parser.add_argument("--local-apk", default="")
    parser.add_argument(
        "--upload-timeout",
        type=int,
        default=GITEE_UPLOAD_TIMEOUT_SECONDS,
    )
    parser.add_argument(
        "--upload-retries",
        type=int,
        default=GITEE_UPLOAD_RETRIES,
    )
    parser.add_argument(
        "--upload-speed-limit",
        type=int,
        default=GITEE_UPLOAD_SPEED_LIMIT_BYTES,
    )
    parser.add_argument(
        "--upload-speed-time",
        type=int,
        default=GITEE_UPLOAD_SPEED_TIME_SECONDS,
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    try:
        return synchronize(args)
    except (SyncError, ValueError) as error:
        token = os.environ.get("GITEE_TOKEN", "")
        print(f"ERROR: {redact_secret(str(error), token)}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
