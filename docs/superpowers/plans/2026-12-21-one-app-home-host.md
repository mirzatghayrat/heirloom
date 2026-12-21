# One-app Home Host Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Heirloom.app alone installs, runs, updates and takes over the home host (service, converter, Immich, remote access), with a checklist for the steps only the owner may do.

**Architecture:** The Python service moves into this repo under `Host/` and ships in the bundle with a pinned Python, ffmpeg, exiftool and smartctl. A signed helper (`HeirloomHost`) registered through `SMAppService.agent` runs the service from a versioned copy in Application Support. The app gains a host checklist (`HostSetup`) whose lines are probes, and a takeover path for the current Mac mini.

**Tech Stack:** Swift 6 toolchain (language mode 5), SwiftUI, ServiceManagement, Python 3 standard library (service), ffmpeg LGPL + VideoToolbox, OrbStack/Docker compose (Immich), Sparkle 2 (self-update).

**Spec:** `docs/superpowers/specs/2026-12-21-one-app-home-host-design.md`

## Global Constraints

- Public MIT repo: no hostnames, addresses, pairing codes, keys, user names or family folder names in code, fixtures or docs; disk folder names are host configuration.
- Third-party binaries are never committed: fetched at build time, pinned, SHA-256 checked; licences in THIRD_PARTY_NOTICES.md.
- Host: macOS 15+, Apple Silicon. Service: Python standard library only.
- All user-facing copy in Chinese, plain words; status lines tick only when the thing was verified working.
- Never change a system/security setting without the owner's click; never delete during install or takeover; never create guest shares.
- Immich is never upgraded without a database backup and the owner's OK.
- Work on the Mac mini is done by the Mac-mini Claude session (`bridge:session_018K77dg5JjGKzBbzGjStuDQ`), with the owner approving there; this session builds and signs.
- Commits: English messages via `-F` file, ending `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Nothing is pushed without showing the owner what becomes public.

## Review Focus

1. The big disk is not mounted yet when the service starts after a reboot: the service must wait and report "硬盘还没接上", not create folders on the internal disk. → test in Task 2.
2. The owner later revokes Full Disk Access: the checklist line must turn back to the owner's step, and media/browse must answer a clear error, not empty lists. → tests in Tasks 4 and 6.
3. Heirloom.app is moved or replaced by an update while the service runs: the service keeps running from its versioned copy and restarts on the new one. → test in Task 4.
4. The disk is nearly full while converting: conversion stops with 507 and leaves no partial file. → test in Task 5.
5. Takeover when Immich or the old service answers slowly or not at all: takeover must not proceed on missing answers; it rolls back. → test in Task 8.

---

### Task 1: Spike — does Full Disk Access reach the helper's children?

Throwaway; nothing from it is kept except the note.

**Files:**
- Create: `scripts/spike-host.sh` (deleted at the end of the task)
- Create: `docs/superpowers/notes/2026-12-host-fda-spike.md`

- [ ] **Step 1:** Build `HeirloomHostSpike.app` here: a minimal app whose helper, registered with `SMAppService.agent(plistName:)`, starts `/usr/bin/python3 -I -c` that lists the photos volume and runs a bundled `ffmpeg -version` plus a 2-second `h264_videotoolbox` encode of a test pattern into `/tmp`. Sign with the Developer ID identity (same lookup as `build-app.sh`).
- [ ] **Step 2:** Put it on the Mac mini through the Family share; send the Mac-mini session the steps: install in /Applications, open, register, read the helper log.
- [ ] **Step 3:** Record result A (without the grant) and, after the owner grants Full Disk Access to the spike app, result B. Pass = B lists the volume and both ffmpeg runs succeed; A is expected to fail listing.
- [ ] **Step 4:** Write the note (results, exact log lines, decision). If B fails: switch Tasks 4–5 to the fallback in the spec (read-only container for reading, writable container for converting) and tell the owner before going on.
- [ ] **Step 5:** Mac-mini session removes the spike app and unregisters it (ask the owner first); delete `scripts/spike-host.sh`; commit the note.

### Task 2: The service moves into the repo

**Files:**
- Create: `Host/service/heirloom_service.py`, `heirloom_butler.py`, `heirloom_scan.py`, `heirloom_media.py`, `heirloom_model.py`, `heirloom_photos.py`, `Host/service/collector/collect.py`
- Create: `Host/service/host_config.py`, `Host/tests/test_*.py`, `scripts/test-host.sh`

**Interfaces:**
- Produces: `host_config.load(path) -> HostConfig` with fields `data_dir, volumes: dict[role, mount], transfer_folder, dropoff, convert_dir, port`; roles are `photos`, `family`, `arslan`. Environment `HEIRLOOM_CONFIG` names the file; the old `HEIRLOOM_*` variables still override.
- Produces: `heirloom_service.main(config: HostConfig)`.

- [ ] **Step 1:** Mac-mini session copies the 0.9.0 files (code only, no `data/`, no `secrets/`) to the share; copy them in, then scrub: every family folder name, hostname and path under the home folder becomes a `HostConfig` field. Check with `grep -rnE` for the names in the owner's notes and for `/Users/`; expected no hits.
- [ ] **Step 2:** Write failing tests: `test_config_defaults`, `test_waits_when_volume_missing` (config points at a missing mount → `/health` reports `disk: "missing"` and no directory is created under it), `test_pairing_token_reused` (existing token file is read, not replaced).
- [ ] **Step 3:** Run `zsh scripts/test-host.sh` (runs `python3 -I -m unittest discover Host/tests`); expected FAIL.
- [ ] **Step 4:** Implement `host_config.py` and route the service's paths through it.
- [ ] **Step 5:** Run the tests; expected PASS. Mac-mini session runs the repo copy on a spare port against a copy of the data folder and compares `/health`, `/media` count, `/photos` totals with the live service; expected equal.
- [ ] **Step 6:** Commit.

### Task 3: Pinned tools inside the bundle

**Files:**
- Create: `scripts/fetch-host-tools.sh`, `scripts/host-tools.lock`
- Modify: `scripts/build-app.sh`, `THIRD_PARTY_NOTICES.md`, `.gitignore`

**Interfaces:**
- Produces: bundle layout `Contents/Resources/Host/{service,python,bin/ffmpeg,bin/ffprobe,bin/exiftool,bin/smartctl,immich}`; `host-tools.lock` lines `name version url sha256`.

- [ ] **Step 1:** Write `fetch-host-tools.sh`: downloads each lock entry into `build/host-tools/`, refuses on hash mismatch (exit 1), skips when present and matching. Python: python-build-standalone `install_only` aarch64-apple-darwin; ffmpeg: an LGPL build with VideoToolbox (or built from pinned source by the script if no trustworthy LGPL binary exists — builder's choice, recorded in the lock).
- [ ] **Step 2:** Verify: tamper one byte in a cached file → script exits 1 naming the tool.
- [ ] **Step 3:** `build-app.sh` copies `Host/service` and the tools into the bundle and signs every Mach-O inside `Resources/Host` (inside-out) before the app; `codesign --verify --strict --deep` passes.
- [ ] **Step 4:** Check: `Heirloom.app/Contents/Resources/Host/python/bin/python3 -I -c 'import sqlite3, ssl'` exits 0; `bin/ffmpeg -hide_banner -encoders | grep videotoolbox` shows `h264_videotoolbox`.
- [ ] **Step 5:** Add licences and source links to THIRD_PARTY_NOTICES.md; commit.

### Task 4: HeirloomHost helper and agent

**Files:**
- Modify: `Package.swift` (new executable target `HeirloomHost`, new library target `HostCore`)
- Create: `Sources/HostCore/HostLayout.swift`, `Sources/HeirloomHost/main.swift`, `Resources/LaunchAgents/dev.aralem.heirloom.host.plist`, `Sources/Heirloom/HostAgent.swift`
- Test: `Tests/HostCoreTests/HostLayoutTests.swift`

**Interfaces:**
- Produces: `HostLayout(home: URL, bundle: URL, version: String)` with `runtime: URL` (`~/Library/Application Support/Heirloom/Host/runtime/<version>`), `dataDir`, `configFile`, `logFile`, `func environment(proxy: String?) -> [String: String]`, `func needsCopy(existing: Set<String>) -> Bool`.
- Produces: `@MainActor final class HostAgent: ObservableObject` with `status: SMAppService.Status`, `func register() throws`, `func unregister() async throws`, `func restart()`.

- [ ] **Step 1:** Tests: `runtimeIsVersioned` (two versions → two folders), `environmentCarriesProxyAndConfig` (proxy `http://127.0.0.1:7899` → `HTTP_PROXY`, `HTTPS_PROXY`, `NO_PROXY` includes `localhost,127.0.0.1,100.64.0.0/10`), `oldRuntimesKeptUntilNewOneRuns` (only versions older than the running one are listed for cleanup, never the running one).
- [ ] **Step 2:** `swift test --filter HostLayoutTests`; expected FAIL.
- [ ] **Step 3:** Implement `HostLayout`; helper `main.swift`: copy `Resources/Host` to `runtime` when missing, read the system proxy (`CFNetworkCopySystemProxySettings`), exec bundled python on `runtime/service/heirloom_service.py`; plist `KeepAlive true`, `BundleProgram Contents/Helpers/HeirloomHost`.
- [ ] **Step 4:** `build-app.sh` places the helper in `Contents/Helpers` and the plist in `Contents/Library/LaunchAgents`, signs the helper first.
- [ ] **Step 5:** Tests PASS; on this MacBook register the agent from a debug menu item, see `/health` on the port from a temp config, unregister. Then quit, rebuild with a new version, check the helper restarts on the new runtime and the old one is still on disk.
- [ ] **Step 6:** Commit.

### Task 5: Converter in the service

**Files:**
- Create: `Host/service/heirloom_convert.py`, `Host/tests/test_convert.py`
- Modify: `Host/service/heirloom_media.py`, `heirloom_service.py`

**Interfaces:**
- Produces: `plan(probe: dict) -> Literal["remux","h264","hevc","unreadable"]`; `Converter(runner, out_dir, free_bytes)` with `start(item_id)`, `state(item_id) -> {"state": "waiting|preparing|ready|failed", "progress": float}`; `/media` reports `can_prepare: true` only when ffmpeg runs and `convert_dir` is confirmed in the config.

- [ ] **Step 1:** Tests: `test_plan_remux_when_codecs_play` (h264+aac in mkv → remux), `test_plan_hevc_for_4k`, `test_plan_rmvb_h264`, `test_one_at_a_time` (two starts → second `waiting`), `test_low_disk_507_no_partial` (free space below estimate → 507, output folder has no file), `test_originals_untouched` (source mtime/size unchanged), `test_can_prepare_false_without_folder`.
- [ ] **Step 2:** Run; FAIL. **Step 3:** Implement with a fake runner in tests; real runner calls bundled ffmpeg with `-progress pipe:1`, writes to `name.part` then renames. **Step 4:** PASS; on the Mac mini after Task 8, convert one RMVB and play it in the app. **Step 5:** Commit.

### Task 6: Host checklist model and probes

**Files:**
- Create: `Sources/Heirloom/Host/HostCheck.swift`, `Sources/Heirloom/Host/HostProbes.swift`
- Test: `Tests/HeirloomTests/HostCheckTests.swift`

**Interfaces:**
- Produces: `enum HostPart: CaseIterable { disk, service, readDisk, finder, converter, docker, immich, tailscale, energy, autoLogin, sharing, pairing }`, `enum HostState: Equatable { done, working(String), owner(String, action: HostAction), problem(String), waiting }`, `struct HostChecklist { func next() -> HostPart?; mutating func update(_ part: HostPart, _ state: HostState) }`, `protocol HostProbe { func check() async -> HostState }`.

- [ ] **Step 1:** Tests: `laterPartsWaitForEarlier` (docker not done → immich `.waiting`), `doneOnlyFromProbe` (no API sets `.done` except a probe result), `revokedAccessGoesBack` (readDisk `.done` then probe says denied → `.owner`), `recommendedNotBlocking` (autoLogin `.owner` does not keep `next()` from reaching `pairing`).
- [ ] **Step 2–4:** FAIL → implement → PASS. Probes: service `/health`; readDisk from the service's own report; converter from `/media.can_prepare`; docker `docker info`; immich `/api/server/ping` + key; tailscale `tailscale status --json`; energy `pmset -g`; sharing `sharing -l`.
- [ ] **Step 5:** Commit.

### Task 7: Checklist screen (mock first) and installers

**Files:**
- Create: `Sources/Heirloom/Host/HostSetupView.swift`, `Sources/Heirloom/Host/HostInstallers.swift`, `Host/immich/compose.yml`, `Host/immich/env.template`
- Modify: `Sources/Heirloom/Snapshot.swift` (`--host` page), `ConnectionSettings.swift` (entry 这台主机)
- Test: `Tests/HeirloomTests/HostInstallersTests.swift`

**Interfaces:**
- Consumes: Task 6 types. Produces: `ImmichSetup.compose(photosMount: String, version: String) -> String`, `ImmichSetup.env(password: String) -> String`, `ImmichBootstrap(client).run() async throws -> (adminEmail, apiKey)`.

- [ ] **Step 1:** Draw the mock with `--snapshot --host demo` for three states (fresh, half done, all done); show the owner; adjust until approved. No installer code before approval.
- [ ] **Step 2:** Tests: `composeHasNoSecrets` (no password in compose), `composeNeverCreatesHostPath` (`create_host_path: false` on the library bind), `composeImagesPinned` (every image has `@sha256:`), `envPasswordRandom` (two calls differ, 32+ chars), `bootstrapSkipsWhenAdminExists` (FakeImmich with existing admin → no sign-up call).
- [ ] **Step 3–4:** FAIL → implement → PASS. Installers: OrbStack and Tailscale downloads check the lock hash and only `open` the installer; energy settings run once through `do shell script … with administrator privileges` (the standard prompt) with the exact `pmset` values from the inventory; deep links `x-apple.systempreferences:` for Full Disk Access, Login Items, Users & Groups, Sharing.
- [ ] **Step 5:** Immich upgrades: when the pinned version in a new Heirloom differs from the running one, the immich line shows `.owner("照片库有新版本")`; its button makes a database dump next to Immich's own backups first, then runs `compose pull && up -d`. Test `upgradeNeedsBackupFirst` (no `pull` call before the dump file exists).
- [ ] **Step 6:** Commit.

### Task 8: Takeover of the current Mac mini

**Files:**
- Create: `Sources/Heirloom/Host/Takeover.swift`
- Test: `Tests/HeirloomTests/TakeoverTests.swift`

**Interfaces:**
- Produces: `Takeover.find() -> OldSetup?` (agents `com.home.heirloom*`, data folder, Immich compose folder), `Takeover.run(_ old: OldSetup) async -> TakeoverResult` (`.done`, `.rolledBack(reason)`).

- [ ] **Step 1:** Tests with a fake launchctl and fake services: `comparesBeforeSwitch` (counts differ → `.rolledBack`, old agents started again), `noAnswerMeansRollback` (old or new service times out → `.rolledBack`), `backupBeforeStop` (data copy exists before any `bootout`), `nothingDeleted` (file list after run ⊇ before).
- [ ] **Step 2–4:** FAIL → implement → PASS.
- [ ] **Step 5:** On the Mac mini, with the owner present and the Mac-mini session watching: install the new Heirloom, run takeover, check the MacBook still pairs, photos/media/butler answer, Immich untouched (same image versions). Then the listed leftovers (sidecar, old agents' files, `heirloom_fs_old`) and the existing guest read-write share (a risk, unchanged by Heirloom) go to the owner as one question.
- [ ] **Step 6:** Commit.

### Task 9: Self-update and converted copies

**Files:**
- Modify: `Package.swift` (Sparkle 2), `Resources/Info.plist` (`SUFeedURL`, `SUPublicEDKey`), `scripts/release.sh`, `Sources/Heirloom/HeirloomApp.swift`, `Sources/Heirloom/HomePage.swift`
- Create: `Host/tests/test_converted_size.py`

- [ ] **Step 1:** Sparkle checks daily; the update key's private half stays in the owner's keychain (never in the repo); `release.sh` signs the zip and writes the appcast entry. After an update on the host, the app calls `HostAgent.restart()` at launch when the bundle version changed; the helper also compares versions at start.
- [ ] **Step 2:** Test `test_converted_size` (service reports total bytes of its own copies only); 备份与服务 shows "转好的片子 N GB" with 清掉, which asks first and only removes files under `convert_dir`.
- [ ] **Step 3:** Release a test version to a draft release, update this MacBook from the previous one, check the app restarts and the version shows. Commit.

### Task 10: Fresh-install proof

- [ ] **Step 1:** On this MacBook, a new macOS user account and a disk image with three APFS volumes standing in for the big disk. Install the release build, go through the checklist; record every owner step and any line that ticked without really working.
- [ ] **Step 2:** Fix what failed (each fix in its owning task's files, with a test), repeat once.
- [ ] **Step 3:** Write the result into the spec's status line; tell the owner what was and was not proven (no clean Mac mini).
