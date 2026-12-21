# Heirloom

A native macOS app for a family's home storage: a Mac mini with a big disk
that holds everyone's files and photos. Heirloom shows what is on the disk
as a map you can open folder by folder, keeps the photo library (Immich) in
the same window, and gives new arrivals a place to be sorted.

![The map of a made-up disk](docs/map.png)

## What it does

- **Map of the disk.** Bubbles for the top two levels, a flow layout deeper
  down. Hover or click opens one level at a time; the side list shows the
  same folders by size.
- **Photos.** The family's Immich library opens edge to edge inside the
  window, with a back button to the map.
- **Drop-off.** Drag files from any Mac onto the app; they land in a
  Drop-off folder on the disk. A Drop-off page sorts them by kind, flags
  files the disk already has, suggests where things usually go, and moves
  them. A move never replaces a file that is already there, and it can be
  undone. Duplicates go to the Mac mini's Trash, never deleted outright.
- **Disk health.** Temperature and SMART counters next to the disk name,
  always visible.
- **Moving in.** Progress of copies still arriving from old disks and cloud
  storage.
- **Menu bar.** One line when all is well, the list of things to look at
  when not.

The interface is in English and Simplified Chinese (Settings › Language).

## How it fits together

The app talks to a small HTTP service on the Mac mini (port 8091) that
counts the disk once a day, reports status and serves the endpoints below.
**That service is not part of this repository.** The app is useful to read
if you want to build something similar; to run it against real data you need
a service that answers the same API.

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
