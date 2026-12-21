# Heirloom

**Your personal AI NAS, on a Mac mini.**

Heirloom turns a Mac mini and one big disk into a NAS for your family:
photos, films and files in one place at home, with an AI butler that keeps
them in order. One Mac app sets the Mac mini up, shows you everything on the
disk, and puts new files where they belong, asking you when it isn't sure.
No account and no cloud of ours: your files stay on your disk.

[![A one-minute tour of Heirloom](docs/tour-poster.jpg)](https://github.com/mirzatghayrat/heirloom/releases/latest/download/heirloom-tour.mp4)

*A one-minute tour, recorded in the app's demo mode: every name and file in it is made up.*

## Download

Get the zip from the
[latest release](https://github.com/mirzatghayrat/heirloom/releases/latest),
unzip it and drag Heirloom to Applications. It is signed and notarized by
Apple, needs macOS 15 or later on an Apple silicon Mac, and updates itself.

To look around a made-up disk without a Mac mini, open Terminal and run
`open -a Heirloom --args -HeirloomDemo YES`.

**Early preview.** The background service that counts the disk and serves
the app does not ship inside Heirloom yet; it is the next thing to land.
Until then Heirloom connects to a Mac mini that already runs it, or shows the
demo. Setting up a new Mac mini from the app alone comes with that service.

## What it does

![The disk as a map](docs/disk.png)

- **See where the space went.** The whole disk as one map: every folder is a
  shape the size of what it holds. Open one to see inside, or switch to kinds
  to see how much is films, photos or backups. Disk temperature and health
  sit next to its name.

![Photos by day](docs/photos.png)

- **Photos and films, from any Mac at home.** The family photo library
  (Immich) runs on the Mac mini and phones send new photos to it by
  themselves; Heirloom shows it by day and year. Films, series and courses
  become one shelf, and files a Mac can't play are converted on the Mac mini.

![The AI butler asks about one file](docs/butler.png)

- **An AI butler puts new files away.** Drag files from any Mac onto the
  window and they land in Drop-off. The butler sorts them the way you
  usually do and asks about the ones it isn't sure of. Ask it for something,
  like "find invoices", and it shows you where each one is. Every move can
  be undone; nothing is deleted, only moved to the Trash. It uses the AI you
  pick (a cloud model with your own key, or one running on your Mac) and
  sends names, counts and sizes, never the files.

![Setting up the Mac mini](docs/host.png)

- **One app runs the Mac mini.** Open Heirloom on the Mac mini and it becomes
  the home host: it checks the disk, sets up the background service, the
  film converter and the photo library, and turns on file sharing. The few
  steps macOS keeps for you are one button each. Backups & Services shows
  what would survive if the disk failed.
- **Menu bar.** One line when all is well, the list of things to look at
  when not.

The interface is in English and Simplified Chinese (the gear menu, Language).

## How it fits together

The app talks to a small HTTP service on the Mac mini (port 8091) that
counts the disk once a day, reports status and serves the endpoints below.
**That service is not in this repository yet** (see Early preview above);
the app carries everything else it needs on the Mac mini: Python, FFmpeg,
ExifTool and smartctl (see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)).

Files are opened, previewed and moved over the Mac mini's SMB shares (or
straight from the attached disk when the app runs on the Mac mini itself).
The disk is expected to have `Family/` (shown as 资料), `Photos/` (照片) and
`Family/搬家中转/Drop-off/`.

| Endpoint | |
|---|---|
| `GET /api/v1/health` | version, schedule of the next full count |
| `GET /api/v1/status` | disk, categories, photo counts, services |
| `GET /api/v1/tree`, `/browse?path=` | the folder tree and one folder's files |
| `GET /api/v1/migrations` | sources being copied in and their progress |
| `GET /api/v1/disks/health` | SMART data per disk |
| `GET /api/v1/dropoff/duplicates` | Drop-off files the disk already has |
| `POST /api/v1/trash`, `/photos/import` | Drop-off files to the Trash or into Immich |
| `POST /api/v1/rescan` | count the whole disk now |

Every endpoint needs `Authorization: Bearer <pairing code>`.

## Build and run

Requires macOS 15 or later and Xcode 16 or later (Swift 6 toolchain).

```sh
scripts/build-app.sh          # builds build/stage.noindex/Heirloom.app
scripts/test.sh               # runs the tests
```

Without a server, start it with made-up data:

```sh
open build/stage.noindex/Heirloom.app --args -HeirloomDemo YES
```

Add `-HeirloomTour YES` and the demo walks through every page by itself
(this is how the product film on aralem.dev/heirloom was recorded).

To sign with your own certificate, put `HEIRLOOM_BUNDLE_ID` and
`HEIRLOOM_IDENTITY` in `local.env` (git-ignored). On first launch the app
asks for the server address and the pairing code and keeps both in the
Keychain only.

## Privacy

Nothing personal belongs in this repository: no addresses, host names,
pairing codes, user names, photos or family names. The demo disk uses
made-up folder names.

## Credits

The map and much of the app's structure come from
[Strata](https://github.com/Glimmer-X/Strata) by Glimmer-X, used under the
MIT License. Its notice is in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

MIT. See [LICENSE](LICENSE).
