# getBible for XTEINK

One Lua reader for X4 Classic, X4 Pro, X4 Neo and X6. The Studio project lives in [app](app) and targets XTApp API 2.40 on compatible Gancao firmware. The host supplies fonts, the keyboard, connectivity and storage. There is no Flutter runtime or WebView.

[Official website](https://getbible.net/) · [App support](https://git.vdm.dev/getBible/support) · [Source code](https://github.com/getbible/xtapp)

The [CrossWire Bible Society](https://wiki.crosswire.org/Frontends:getBible) lists getBible as a front end for the SWORD Project. The [getBible builder](https://github.com/getbible/v3_builder) keeps every Bible translation in the API in sync with its source SWORD module. Downloaded copies remain available offline.

Open **Menu → About** to see the project details. Select a link to display its address and a QR code for your phone. The reader creates the code offline. **Reading controls** opens the key and touch guide.

## Reading

On the first launch, getBible opens the daily Scripture in the **King James Version**. With no usable clock or network it can still open the bundled KJV John 3. Normal exits save the last translation, book, chapter, verse and position within a split verse. A new day never moves an existing reading position.

| Action | Keys | Touch |
| --- | --- | --- |
| Open menu | Back | Tap the small header |
| Turn pages or move between chapters | Left or Right | Swipe or tap a footer arrow |
| Select a verse | Up or Down, then OK | Tap the verse number or text |
| Open an item | Up or Down, then OK | Tap its row |
| Go back or stop a transfer | Back | Tap Back |

Use **Books and chapters** and **Go to verse** to navigate. **Translations → Open** keeps the same reference where available. Use **Verse layout** to choose separate verse lines or flowing paragraphs with selectable inline numbers. The reader respects paragraph markers supplied by the source and offers four text sizes.

Open a verse to add a bookmark, write a note, choose a favorite or consult dictionaries and commentary. Dictionary lookup accepts a word or a Strong’s number. Strong’s numbers present in a translation are also offered directly. Personal entries are local to a translation and verse. The reader retains up to 300 annotated references, with notes up to the system keyboard limit of 256 UTF-8 bytes each.

## Daily Scripture and the sleep screen

- **Open today’s Scripture** uses the selected Bible. The [daily feed](https://github.com/trueChristian/daily-scripture) supplies the reference and date. The text, local book name and exact verse IDs come from [getBible v3](https://api.getbible.net/v3/). A missing passage in an edition cannot be silently replaced by text from another edition.
- Choose **Set as favorite** on a verse. Under **Sleep screen → Show on sleep screen**, choose **Daily verse** or **Favorite verse**. Favorites keep their original text and translation even if the book is later removed. Neither notes nor bookmark details appear on the sleep screen.
- **Preview** uses the actual lock renderer. Tap or press Back to return. **Enable** requests system confirmation. **Disable** returns control to the previous system choice. This integration works during device sleep. A powered-off reader cannot fetch data.
- The local date chooses one of three monochrome scenes, the Sea of Galilee, Bethlehem or the Mount of Olives. The same scene can recur on consecutive days. Each has a portrait and a landscape composition with the getBible.life signature built into the artwork.
- Daily mode checks the device date on each permitted wake. The firmware schedules checks hourly where supported. A current reading needs no network. After a failure the locked reader can retry in the next four-hour window. A new date or edition starts a fresh attempt. The firmware can defer connections, including at low battery. Offline and Favorite modes make no sleep-screen requests.
- The date shown belongs to the saved reading. Failed updates leave the last successful reading for that edition intact. The bundled John 3:16 fallback has no daily date. A long daily passage can show its first complete verse with the corresponding reference.

## Downloads and privacy

Open **Downloads** to save a book or an entire translation. Keep the app in the foreground while the transfer runs. Back stops it. Run the same command again to resume. **Saved chapters** lists the local material. **Offline** blocks network requests and **Online** permits them again. Removing a translation's downloaded text preserves personal entries.

The XTApp network API can save at most 8 MiB in one response. A one-byte range request checks the translation's uncompressed size. When the whole edition fits, the reader downloads it in one file. Larger editions and unknown sizes use the book endpoints. A book that cannot be downloaded as one file can fall back to individual chapters. An interrupted connection is retried twice with backoff. A failed card write stops the operation so the user can check available storage.

The importer reads 32 KiB at a time, retains paragraph starts and Strong’s numbers, and writes compact records with checksums to a data file and index per translation. Existing valid chapters are reused. A completed download can be verified and reopened offline. The KJV v3 sample had 60,489,949 source bytes and occupied about 7.6 MiB after import. Allow extra card space for the temporary response during download.

- **Search saved chapters** checks the selected Bible on the device and returns up to 100 matches. Lua's built-in case folding covers ASCII. **Online search** sends the query to [getBible Search](https://search.getbible.net) and pages through the results.
- Public chapter, catalogue and dictionary index files live in the app’s card directory. The app uses private storage for notes, bookmarks, daily readings and the most recent 96 study answers. Read a study entry online first to make it available offline.
- Scripture requests identify the requested edition and reference. Study requests go to the [dictionaries](https://dictionaries.getbible.net) and [commentaries](https://commentaries.getbible.net) services. Notes and bookmarks stay on the reader. Private app storage is not an encrypted backup.

## Interface languages

The selected translation's language code chooses the interface, including dialogs, prompts, reading controls and error messages. The language map is bundled for offline startup and updated in memory from the translation catalogue. Scripture, source names, license text and personal content keep their original wording.

The 52 translated packs contain 91 labels each, following [getbible/app](https://github.com/getbible/app/blob/b1ed703375643c84dcdf840401a75d9cbc55f078/docs/LOCALIZATION.md). Some historical codes share a modern language. The reference app's 16 untranslated codes and unknown editions use English. The XTApp text renderer rejects right-to-left runs. The six affected UI codes (ar, cop, hbo, he, prs and syr) use English controls and unsupported text can appear as [RTL]. The translations are machine-assisted and need native-speaker review. Script coverage also depends on the device font.

To verify regenerated packs, supply the matching Flutter source checkout. Omit the final flag to regenerate them.

```sh
node scripts/locales.mjs ../app --check
```

## Test, preview and distribute

Install Lua 5.5, Bash, jq, zip, unzip and coreutils. The offline tests use the public lifecycle with a simulated host. CI builds Lua 5.5.0 with 32-bit integer and float widths and runs the same suite.

```sh
bash scripts/check.sh
```

GitHub Actions runs on pull requests, pushes to main and manual dispatches. It publishes a **getbible-studio-source** artifact containing the checked Studio source ZIP and its SHA-256 checksum. The ZIP has the manifest at its root. This is source for Studio. Device installation and signing are managed by Studio.

To preview locally, install the [official Studio MCP](https://github.com/linchuanXu/xtapp-studio-mcp-intl) and use Node.js with the configured Codex profile. Alternatively, set XTAPP_MCP_DIR to the installed plugin directory containing mcp/server.bundle.mjs.

```sh
node scripts/studio.mjs x4_pro
```

Other targets are x4_classic, x4_neo and x6. If prompted, open the private Studio URL and sign in, keep the tab open, then run the command again. Rerun after edits. Keep session links and credentials out of Git and CI logs.

The Studio integration requires a signed-in author session. Use **Save** in Studio to persist the cloud project. Before submitting a store release, verify the listing and media, push to a physical device for self-testing, check sleep and wake with Wi-Fi disabled and enabled, and submit through Studio's review flow. CI stops at the source artifact.

## Sources and notices

Copyright © 2026 [True Christian Church](https://truechristian.church/). The getBible XTApp source code is released under the [Apache License 2.0](LICENSE).

The interface resources derived from getbible/app carry their upstream [GPLv3](app/data/gpl-3.txt) terms. The [bundled notices](app/data/credits.txt) include the getBible.life artwork and the KJV2003 text and Strong’s data shipped with the reader. Each translation and study module retains its own terms. The JSON helper under tests is MIT-licensed and excluded from the Studio package.

To reproduce the bundled chapter and language map from v3, run the following commands from the repository root and review the resulting changes.

```sh
set -eo pipefail
curl -fsSL https://api.getbible.net/v3/kjv/43/3.json | jq -ce -f scripts/chapter.jq > app/data/john3.json
curl -fsSL https://api.getbible.net/v3/translations.json | jq -ce 'map_values(.lang)' > app/data/languages.json
```
