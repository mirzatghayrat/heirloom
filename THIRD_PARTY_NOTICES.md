# Third-party notices

Heirloom is built on [Strata](https://github.com/Glimmer-X/Strata), used under
the MIT License. Its copyright notice and license follow.

```
MIT License

Copyright (c) 2026 Glimmer-X

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## Tools carried for the home host

Heirloom.app carries these programs in `Contents/Resources/Host`. They are not part of this
repository: `scripts/fetch-host-tools.sh` downloads the exact versions named in
`scripts/host-tools.lock`, refuses any download whose SHA-256 differs, and builds the ones that
come as source. Each keeps its own licence.

| Tool | Version | Licence | Source |
|------|---------|---------|--------|
| CPython (python-build-standalone) | 3.13.18, release 20261215 | Python Software Foundation License 2; bundled libraries under their own licences (OpenSSL: Apache 2.0, SQLite: public domain, others listed in the distribution) | https://github.com/astral-sh/python-build-standalone |
| FFmpeg (`ffmpeg`, `ffprobe`) | 8.1.4 | GNU LGPL 2.1 or later. Built without `--enable-gpl` and `--enable-nonfree`, linked only against Apple's system libraries | https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz |
| ExifTool | 13.69 | Same terms as Perl (Artistic License or GNU GPL 1 or later) | https://exiftool.org |
| smartmontools (`smartctl`) | 7.5 | GNU GPL 2 or later | https://github.com/smartmontools/smartmontools/releases/tag/RELEASE_7_5 |

The FFmpeg build is configured as:
`--disable-autodetect --disable-gpl --disable-nonfree --disable-doc --disable-ffplay
--disable-network --disable-debug --enable-videotoolbox --enable-audiotoolbox --enable-zlib
--enable-bzlib --enable-iconv`. The exact source for every tool is the URL and hash in
`scripts/host-tools.lock`; the build steps are in `scripts/fetch-host-tools.sh`.

## Self-update

Heirloom.app embeds [Sparkle](https://github.com/sparkle-project/Sparkle) 2.11.0
(`Contents/Frameworks/Sparkle.framework`), used under the MIT License; its licence text ships
inside the framework. Updates are accepted only when signed with the project's update key; the
private half of that key is kept off the repository, in the maintainer's keychain.
