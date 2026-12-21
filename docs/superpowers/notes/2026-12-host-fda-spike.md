# Spike: does file access granted to Heirloom reach its helper's children?

Date: 2026-12-21. Throwaway app `HeirloomHostSpike` (Developer ID signed, hardened runtime),
helper registered with `SMAppService.agent`, `BundleProgram Contents/Helpers/spike-helper`.

Run on the owner's MacBook, not the Mac mini: the Mac mini was out of reach over Tailscale that
hour. The question is macOS behaviour (TCC attribution for a login agent), which is the same on
both; the external USB disk on the MacBook stood in for the big disk.

## What the helper tried

For the Desktop, Documents and every volume under /Volumes: list it directly, list it through
`/usr/bin/python3 -I` started as a child, and list it through a Mach-O shipped inside the bundle
(`Contents/Resources/bin/ls`, signed with the app's identity) started as a child.

## Results

- First access blocked in `open()` and macOS showed a privacy prompt. The prompt named the app,
  **HeirloomHostSpike**, not the helper. The owner allowed it.
- After that, all 15 checks passed (5 places x helper, python child, bundled child), also after a
  clean signed reinstall and restart of the agent. No further prompt.
- Login Items listed the agent as "HeirloomHostSpike, running in background".

## Decision

The responsible process for the helper and everything it starts is the app. So one grant to
Heirloom covers the bundled Python, ffmpeg, exiftool and smartctl: no container is needed to read
the disk, and the spec's main design stands (no fallback).

On a host that nobody sits in front of, per-folder prompts are not good enough: they block the
service until someone clicks. The checklist asks for Full Disk Access for Heirloom (one switch in
System Settings, the owner's click), and the service reports "waiting for access" rather than
hanging: Task 2/4 must not touch protected paths on the main thread of the service before the
readDisk probe says yes.

The Mac mini itself is checked again during takeover (Task 8).

## Clean-up

Agent unregistered, app removed, its privacy grants reset with `tccutil reset All
dev.aralem.HeirloomHostSpike`, logs removed.
