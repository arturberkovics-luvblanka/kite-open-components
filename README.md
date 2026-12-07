# Kite open-source components

Kite (https://trykite.dev) is a free web browser for Mac by Artur Berkovics. Kite itself is not open source,
but it includes open-source components. This repository holds the complete corresponding source code of the
components licensed under the GPL and LGPL, including any changes made for Kite and the scripts used to
build them, as required by those licences.

Each Kite release has a matching tag here (for example `v0.1.9`) whose folder contents correspond exactly to
that version's binaries:

| Component | Licence | In Kite |
|---|---|---|
| AdGuard SafariConverterLib (with Kite's changes) and Kite's `kite-filter-tool` | GPL-3.0 | separate helper program |
| AdGuard Scriptlets, AdGuard ExtendedCss, uBlock Origin scriptlets | GPL-3.0 | injected into web pages |
| Filter lists: AdGuard, EasyList, EasyPrivacy, uBlock filters | GPL-3.0 | converted blocking rules |
| FFmpeg, LAME | LGPL-2.1 or later | separate programs |
| yt-dlp (packaged program) | Unlicense / GPL-3.0-or-later components | separate program |

Questions: legal@trykite.dev
