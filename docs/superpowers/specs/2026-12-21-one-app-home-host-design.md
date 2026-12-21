# Heirloom as one app: installing the home host from the app itself

Status: draft for the owner's approval (2026-12-21).

## Intent

The owner wants Heirloom to be the whole product. On a new machine they install
one app, Heirloom, and everything Heirloom needs comes with it: the service that
serves the disk, the film converter, the photo library (Immich), the butler.
No separate installers, no Terminal, no list of things to set up by hand.

Today the viewer side already works that way: Heirloom on a MacBook is one app.
The host side does not. The service on the Mac mini (Python, about 5,300 lines)
lives outside the Heirloom repository, in a home folder, with three hand-made
LaunchAgents, a hand-built Docker image, a hand-written Immich compose file and
Homebrew packages. A new Mac mini would mean repeating about ten manual steps
from notes. The converter is missing entirely, which is why films cannot play.

Why now: films need a converter, and the owner does not want "install this
extra thing" to be the answer, now or on the next machine.

## Goals

1. One app. The host service, its helpers and its updates ship inside
   Heirloom.app. Updating Heirloom on the host updates the service.
2. On a Mac with the big disk attached, Heirloom offers "This Mac is the home
   host". From there it installs and starts everything it can by itself and
   shows a checklist with one line per part, each ticked when it really works.
3. What macOS only lets a person do (permissions, sign-ins, a password for
   admin changes) appears in the same checklist as a step with a button that
   opens the exact place, and the line ticks itself when Heirloom sees it done.
4. The film converter is part of the host: films are converted on demand, only
   the one being played, with the Mac's hardware encoder.
5. The current Mac mini moves to the new setup without losing anything: its
   data, its Immich library, its pairing with the MacBook.

## Non-goals

- Formatting or partitioning disks. Heirloom detects the volumes it expects and
  says what is missing; the owner uses Disk Utility.
- Moving data in (cloud downloads, old drives). That stays the butler's and the
  owner's work.
- Managing the network proxy the Mac mini needs on its current network. Heirloom
  reads the system proxy and passes it on; it does not install a proxy.
- An iPhone app.

## Anti-goals (would make this a failure even if it works)

- Heirloom changing a system or security setting without the owner clicking it.
- Heirloom deleting anything during install or takeover. Old files are left in
  place and listed; removing them is asked separately.
- Two apps, or an installer that has to be fetched separately.
- A checklist that shows a tick for something that is not actually working
  (standing rule: status must match reality).
- Opening the disk to guests. The installer never creates guest or
  read-write-for-everyone shares.

## Constraints

- The repository is public (MIT). No hostnames, addresses, pairing codes, keys,
  user names or family folder names in code, fixtures or docs. Folder names on
  the disk are configuration on the host, never constants.
- Third-party binaries are not committed. Build scripts fetch pinned versions
  and check their SHA-256; licenses go into THIRD_PARTY_NOTICES.md.
- macOS 15 or later on the host (same as the app). Apple Silicon.
- The owner is not a programmer: all copy in Chinese, plain words.
- The app is Developer ID signed; the bundled helpers are signed with it.

## Approaches considered

A. **One app carries the host (chosen).** Heirloom.app bundles the service,
   a Python runtime, the converter and the other tools, registers the service
   with macOS as its own login item, and drives the rest (OrbStack, Immich)
   through a checklist. One thing to install, one thing to update.
B. **A separate host installer package.** Simpler to build, but it is the "install
   another thing" the owner rejected, and it drifts from the app's version.
C. **Everything in Docker.** Still needs OrbStack first, cannot move files with
   Finder or read disk health, and reading the external disk from containers is
   what forced the current workaround. More moving parts, not fewer.

The owner chose A on 2026-12-21.

## Design

### What is inside Heirloom.app

```
Heirloom.app/Contents/
  MacOS/Heirloom                    the app (unchanged role on a viewer Mac)
  Helpers/HeirloomHost              small signed launcher (Swift)
  Library/LaunchAgents/dev.aralem.heirloom.host.plist
  Resources/Host/
    service/…                       the Python service (moved into this repo)
    python/…                        pinned relocatable CPython (python-build-standalone)
    bin/ffmpeg, bin/ffprobe         pinned LGPL build with VideoToolbox
    bin/exiftool/…                  pinned ExifTool (runs on the system perl)
    bin/smartctl                    pinned smartmontools build (disk health)
    immich/compose.yml, immich/env.template
```

- The service source moves from the Mac mini into `Host/service/` in this repo,
  scrubbed of anything private, with its own tests run by `swift test`'s sibling
  script (Python unittest, standard library only, as today).
- Python: a pinned standalone CPython inside the bundle, so the host needs no
  Command Line Tools and the version no longer depends on what Apple ships.
  The service stays standard-library only.
- ffmpeg: an LGPL configuration (no GPL encoders); decoding of the old formats
  and encoding through `h264_videotoolbox` / `hevc_videotoolbox`, so a two-hour
  film converts in minutes, not the hours software encoding would take.

### Running the service

- Heirloom registers `dev.aralem.heirloom.host` with `SMAppService.agent`.
  macOS shows it under Login Items as Heirloom; the owner can see and stop it
  there. No hand-written plists in the home folder.
- The agent runs `Helpers/HeirloomHost`, which sets up the environment
  (data folder, ports, proxy read from the system) and starts the bundled
  Python on the service. Because the helper is the responsible process, one
  Full Disk Access grant for Heirloom covers the service and everything it
  starts (Python, ffmpeg, exiftool). With that grant the service reads the
  external volumes directly, and the read-only Docker sidecar is no longer
  needed. **To verify first (spike, see Risks).**
- Data lives in `~/Library/Application Support/Heirloom/Host/` (data, secrets
  0700, logs, caches). On the current Mac mini the existing data folder is used
  where it is (see Takeover).
- Updating the app re-registers the agent and restarts the service; the
  service's version is the app's version. The MacBook already compares versions
  over `/health`; a viewer older than its host says so.

### The host checklist

Shown on the host when "This Mac is the home host" is chosen, and later under
设置 › 这台主机. One line per part; each line is one of: done (tick), Heirloom is
doing it (progress), the owner's step (button), problem (plain reason and retry).

| Part | Who | How Heirloom does or checks it |
|---|---|---|
| Big disk and its volumes | owner, if missing | Detects the expected volumes by role (photos, family files, Arslan); names are picked by the owner once and stored on the host. |
| Heirloom service | Heirloom | `SMAppService` register; owner approves once in Login Items if macOS asks. Ticked when `/health` answers. |
| Read the big disk | owner | Button opens Privacy & Security › Full Disk Access; ticked when the service reports it can list the volumes. |
| Move files with Finder | owner | First real move triggers the Automation prompt; the line explains it beforehand and ticks after the first success. |
| Film converter | Heirloom | Bundled; ticked when `ffmpeg -version` runs from the service and a 2-second test clip encodes with VideoToolbox. Output folder on the disk is shown and confirmed by the owner before it is created. |
| Docker engine (OrbStack) | Heirloom + owner | Heirloom downloads the pinned OrbStack release, checks its hash, opens it; the owner approves its helper and its access to volumes. Ticked when `docker info` answers. |
| Photo library (Immich) | Heirloom | Writes compose and `.env` (random DB password, library on the photos volume, pinned images, `create_host_path: false`), starts it, creates the admin account and an API key through Immich's own API, sets the recommended ML model. Ticked when Immich answers with the key. The admin password is shown once to the owner and stored in the keychain. |
| Remote access (Tailscale) | Heirloom + owner | Downloads the pinned standalone Tailscale, opens it; the owner signs in with their own account. Ticked when the host has a tailnet name. |
| Never sleep, restart after power loss | owner (one password) | One button runs the energy settings through the standard administrator prompt; ticked when `pmset -g` shows them. |
| Start after a restart | owner | Button opens Users & Groups › Automatic login, with the note that FileVault must be off for it; ticked when set. Listed as recommended, not required. |
| File sharing for the MacBook | owner | Button opens Sharing › File Sharing with the folders to add listed; ticked when those shares exist. Guest access is never suggested. |
| Pair a viewer Mac | owner | Shows the pairing code to copy on the MacBook, as today. |

Order: disk → service → read the disk → converter → Docker → Immich → the
rest. A later step that depends on an earlier one waits with "等上一步".

### Converter behaviour

- `/media/{id}/prepare` starts one conversion; one at a time, others queue.
- Remux when only the container is wrong (31 files today), otherwise
  VideoToolbox H.264 (or HEVC for 4K), AAC audio, MP4.
- Output in a Heirloom folder on the disk the owner confirmed; originals never
  change. The app already shows queue, progress and failure.
- Free-space guard as today (507 when the disk is low).

### Takeover of the current Mac mini

1. Install the new Heirloom on the Mac mini (the MacBook keeps working).
2. Heirloom finds the old service (`com.home.*` agents, old data folder, the
   Immich compose folder) and shows "接管现在这套" with what it will do.
3. It starts its own service on a spare port against the **existing** data
   folder and the existing Immich, compares answers with the old service, then
   stops the old agents (unload, not delete) and moves to the usual port.
   The pairing token is the same file, so the MacBook stays paired.
4. Old files, the read-only sidecar and the old Tailscale daemon stay in place;
   Heirloom lists them and asks before removing any of them.
5. The current guest read-write share is shown to the owner as a risk to
   decide on; Heirloom does not change it.

## Decisions settled after the builder check (marked as the designer's calls)

- **Where it is built and proven.** The Mac mini's own Claude session has shell
  access there and runs the spike and the takeover. The fresh-install path is
  proven on a second macOS user account and on this MacBook with a disk image
  standing in for the big disk; the doc does not claim a clean Mac mini test.
  *(designer's call)*
- **Immich on takeover stays exactly as it is**: its own compose file, its
  own image versions, its database. Heirloom adopts it in place. An Immich
  upgrade is never automatic: Heirloom shows it, makes a database backup first
  and waits for the owner's OK (Immich migrations cannot be undone).
  *(designer's call; matches the standing "don't click Immich's upgrade" rule)*
- **Tailscale on takeover stays as it is** (the existing daemon, which already
  works through the local proxy, and the same tailnet name the MacBook uses).
  The checklist only checks it. The standalone Tailscale download is for fresh
  hosts only, and is skipped when any Tailscale is already running.
  *(designer's call)*
- **Updates reach the host by themselves.** Heirloom gains a standard signed
  self-update (Sparkle, from the project's GitHub releases), on both Macs.
  On the host, the helper notices a new app version, finishes running jobs,
  stops the service, and starts it again from the new bundle; the service never
  runs from a bundle that is being replaced (the helper copies `Host/` to a
  versioned folder in Application Support and runs it from there).
  *(designer's call; the mainstream way for a Mac app outside the App Store)*
- **No two services on one data folder.** Takeover copies the data folder as
  a backup, stops the old agents, starts the new service on the usual port,
  and checks its answers against what the old one reported just before. If
  anything differs, it stops the new one and starts the old agents again.
  *(designer's call)*
- **Converted films are kept** (that is the point of converting once). Their
  total size shows on 备份与服务, with one button to clear them; clearing asks
  first like every deletion and only ever touches Heirloom's own copies.
  *(designer's call)*

## Risks and what to check first

1. **Full Disk Access through the helper** (highest). Before building the
   checklist, a spike: a signed `SMAppService` agent starting bundled Python
   that lists `/Volumes/<disk>` and runs ffmpeg there, with and without the
   grant. If macOS does not carry the grant to the children, the fallback is
   the current read-only container for reading and a writable one for the
   converter (software encoding, slower).
2. Proxy on the current network: OrbStack image pulls, Tailscale and Immich
   model downloads need the local proxy. Heirloom passes the system proxy to
   what it starts; the proxy app itself stays the owner's.
3. Immich admin creation through the API only works on a fresh server; on
   takeover it is skipped.
4. Bundle size grows by roughly 150–200 MB (Python, ffmpeg). The viewer Mac
   carries it unused; acceptable for one app, revisit if it matters.
5. Licences: ffmpeg LGPL build and smartmontools (GPL) as separate executables,
   with notices and source links in THIRD_PARTY_NOTICES.md.

## Left to the builder

- Exact pinned versions and hashes; the fetch script layout.
- Python service layout inside `Host/service/` and its tests.
- Wording of each checklist line (Chinese, plain), following existing copy.
- How the checklist looks: a mock first (standing rule for new panels).
- Release work for self-update: notarized, signed update feed on GitHub releases.
