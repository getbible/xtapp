# getBible for XTEINK

One Lua reader for X4 Classic, X4 Pro, X4 Neo and X6. The Studio project lives in [app](app) and targets XTApp API 2.40 on compatible Gancao firmware. The host supplies fonts, the keyboard, connectivity and storage. There is no Flutter runtime or WebView.

[App Functionality Support](https://git.vdm.dev/getBible/support) · [API Documentation](https://getbible.net/) · [Source code](https://github.com/getbible/xtapp)

The [CrossWire Bible Society](https://wiki.crosswire.org/Frontends:getBible) lists getBible as a front end for the SWORD Project. The [getBible v2 builder](https://github.com/getbible/v2_builder) keeps every Bible translation in the API in sync with its source SWORD module. Downloaded copies remain available offline.

Open **Settings → About** for the CrossWire wiki entry, [CrossWire Module Integration](https://getbible.net/project/builders/), app functionality support, API documentation, source code, the Apache license and the copyright notice. Select a link to display its address and a QR code for your phone. The reader creates the code offline. **Settings → Reading controls** shows the physical directions available on this device and includes a help guide.

GetBible API requests specify `User-Agent: XTAppGetBible/1.0`. The identifier is the same for everyone. It includes no personal or device identifiers. Studio runs in a browser, which may substitute its own user agent. If a browser rejects the header before receiving an HTTP response, the reader can retry with the original headers. The GitHub font downloads and daily reference feed use the host defaults.

## Reading

On first launch, getBible uses the device language to open today’s Scripture and localise the controls. No setup or font download is required. English, unmatched languages, missing fonts and unavailable passages fall back to the **King James Version**. Change Bibles at any time under **Menu → Translations**. The reader remembers your Bible, book, chapter, verse and position within a split verse. Changing the system language later leaves your selection intact.

The reader checks the cache first and lets XTApp reconnect to saved Wi-Fi unless you have enabled offline mode. If the date or passage is unavailable even in KJV, it opens the bundled KJV John 3. Until you navigate, the next launch retries the original choice without detecting the language again.

The [first-launch defaults](app/domain/edition.lua) cover 20 XTApp locales. To change a default, edit the language mapping there. Prefer the oldest documented complete edition, checking book and chapter coverage in the [v2 catalogue](https://api.getbible.net/v2/translations.json) and each edition’s data. The module update date is separate from the translation date. Simplified and Traditional Chinese have separate editions. Arabic, Malay, Indonesian and Tibetan currently use KJV.

| Action | Keys | Touch |
| --- | --- | --- |
| Open navigation | Back | Tap the three lines |
| Search | Back, then Search | Tap the magnifying glass |
| Settings | Back, then Settings | Tap the sliders |
| Browse books | Back, then Books and chapters | Tap the reference |
| Move in a grid | Direction keys, then OK | Tap a cell or swipe to change page |
| Turn pages or move between chapters | Left or Right | Swipe or tap a footer arrow |
| Select a verse | Up or Down, then OK | Tap the verse number or text |
| Open an item | Up or Down, then OK | Tap its row |
| Go back or stop a transfer | Back | Tap Back |

**Settings → Reading controls** lets you select a button and choose its direction. Assignments swap so each direction stays reachable. On two-button touch readers you can assign both buttons to page turns. **Restore defaults** resets only this model. The reader saves each change immediately and retains it through same-app updates. Back, OK and gestures stay unchanged.

The header follows the device’s touch capability. On X4 Classic the reference and translation use the full width. Press Back once while reading to open the menu, use the direction keys to move, and press OK to select. Back inside a menu returns one level.

**Books and chapters** offers the current book, testament groups, other books when present, and a name search. The grids follow each edition’s published books and chapters. Underlined chapters are saved locally. **Go to verse** uses the actual verse numbers. **Translations → Open** keeps the same reference where available. **Settings** offers four text sizes and separate verse lines or continuous text with selectable inline numbers. Bible v2 supplies plain verse text. The continuous layout follows the screen width.

Select a verse to bookmark it, write a note, share it, choose a favorite or study it. In **Dictionary**, choose a word or enter a word or Strong’s number. Bible v2 chapters have no token-level links. Notes appear in smaller italic text under the verse, with a short line in the margin. This works in both verse and paragraph layouts. Notes stay with the original translation and verse. Private storage holds up to 300 annotated references, including earlier single-star bookmarks. Each note can use up to 256 UTF-8 bytes.

Open **Edit note** from a verse or the Notes list to change its text. **Delete note** is inside the editor and asks for confirmation. Cancel returns to the draft. On Classic, use Up or Down to choose between editing and deleting, then press OK.

## Dashboard shortcut

On devices with Dynamic Desk, open GetBible once and return to the desktop. Use the **Dynamic Desk editor in the XTEINK phone app** to place **GetBible** and choose a size. Tap anywhere on the tile to open the reader. The reader itself has no widget picker. X4 Classic has no Dynamic Desk.

On X4 Pro, enable **Settings → Network → Interconnect**, pair the reader through **Nearby Devices** in the phone app and open the connected reader’s desktop editor. If GetBible is missing, open **GetBible → Settings → Dynamic Desk** on the reader. This refreshes the current tile and reports the result from the device. **Saved locally** and a list of sizes mean the reader accepted the widget data. Reconnect the phone and reopen the editor. An error of `not_found` means the running package does not recognise the widget ID. An error of `not_supported` means the host has no usable desk. This check does not change the desktop layout.

| Size | Content |
| --- | --- |
| 1×1 | Open Bible icon |
| 2×1 | Reference, translation and a four-line preview |
| 2×2 | Reference, translation and up to eight lines of Scripture |

The first opening uses the daily Scripture when available. With no daily reading available, the tile follows the reader’s offline starter passage. When you leave the app, the widget remembers the verse where you stopped. Longer verses continue in the reader. The dashboard uses the same saved position and makes no network requests of its own. Notes and bookmark details stay private. The separate sleep screen keeps its own daily or favorite verse setting.

## Bookmarks

- **Menu → Bookmarks** combines personal and [shared topics](https://getbible.net/api/bookmarks/). Search using either the local or English name. Each topic shows verses in the current Bible, including bookmarks created in other translations.
- Open a topic to see the Scripture below each reference. The reader checks the current chapter and saved chapters first. It sends only the missing coordinates on the visible page and the selected edition to [Query v2](https://getbible.net/api/query/v2/). Select a row to open the chapter directly at that verse.
- Select any verse in the reader to see its topic names. **Bookmark verse** puts existing assignments first. Select a plus to add the verse, or a star to remove it from just that topic. Each change saves immediately. **New topic** creates a topic and adds the verse in one step.
- Personal topics have **Rename topic** and **Delete topic** actions below the verses. Earlier stars appear once under **My bookmarks**. Removing a star keeps notes written in every edition.
- The app includes 61 shared topics, 2,155 verse assignments and topic names from the 54 published locale files. The reader checks for updates weekly when connected. **Downloads → Bookmark topics** can refresh or remove downloaded updates. Your own topics and changes remain private and survive catalogue refreshes.

To regenerate the packaged catalogue, run `node scripts/bookmark-pack.mjs DIRECTORY` with the [index.json](https://bookmarks.getbible.net/v1/index.json) and [all.json](https://bookmarks.getbible.net/v1/all.json) files in that directory. The script checks the published SHA-256 digest before writing the shared coordinates and translated names.

## Commentary

Choose **Commentary → Favorites** on a verse to pin or unpin modules. Favorites appear first in the commentary list and as shortcuts on the verse menu. A star alone uses no download space.

### Download a commentary

1. Open **Downloads → Commentary** from the main menu, or **Commentary → Downloads** from a verse.
2. Select a title or choose **Download • Favorites** to get all favorites that are missing or incomplete. The batch action is also available in **Commentary → Favorites**. Review the estimated source size and confirm.
3. Keep the reader open during the transfer. Back cancels it. Choosing Download again resumes with the missing books, or missing chapters for an oversized book. Finished books remain readable after an interruption.
4. Once a title says **Available offline**, open any verse covered by that commentary, including those you have never read. The commentary follows the same book, chapter and verse across translations. Download the Bible as well to read referenced Scripture without Wi-Fi.

For a saved title, **Refresh** checks for a new revision and downloads changed books. **Remove download** clears the archive. It keeps your favorites, notes, bookmarks and separate cache of previously opened answers. Unpinning a favorite also leaves downloaded material on the card.

The reader uses the [Commentaries v1 API](https://getbible.net/api/commentaries/v1/). It retrieves a whole commentary when it fits the 8 MiB transfer limit and otherwise uses the published book or chapter documents. It checks the coverage index and chapter bytes against the published SHA-256 manifest before indexing them. A favorites batch shares one manifest. Each title uses a data file and an index on the card, independent of the recent-answer cache. Local reads check each 32 KiB block. Very long entries open in numbered sections.

If the connection drops while getting the 1.95 MB manifest, a new download can use the smaller checksums packaged with the app. These cover 30 titles and take about 99 kB before compression. Each book must match the checksum of its ordered chapter digests before any of its entries become readable. A different edition requires the current manifest. **Refresh** always requires the online manifest. Maintainers can regenerate the snapshot with `node scripts/commentary-checksums.mjs hashes.json` using the [published manifest](https://commentaries.getbible.net/v1/hashes.json).

Treasury of Scripture Knowledge uses about 49 MB for all 66 books in the tested edition. Leave additional room for the manifest, temporary transfers and updates. Refresh appends revised data and preserves the previous book until its replacement is verified. Removing and downloading a title again reclaims space occupied by superseded data.

### Follow references

Tap an underlined citation in a commentary to preview the corresponding passage. On Classic, use Up and Down to select a citation, OK to open it and Left and Right to turn pages. **References** lists every structured target even when the printed text cannot be matched. A citation with several possible destinations opens a short list. Earlier cached answers keep working offline and gain inline links when refreshed online.

Back restores the commentary page and selected citation. **Go to verse** moves to the referenced chapter. **Bookmark verse** saves a referenced verse to a topic without leaving your place. For a passage, select the verse to save.

## Search and sharing

Tap the magnifying glass or choose **Menu → Search**. The first search opens the keyboard directly. Enter a phrase to search the selected edition, or dismiss the keyboard to set filters first. The reader requests a screenful from [Search v2](https://getbible.net/api/search/v2/) and lets the device join a saved Wi-Fi network. When a connection fails or you explicitly choose **Offline**, it searches saved chapters instead. Zero online matches remain a valid result.

Select a result to open its verse. Open Search again to return to the selected hit. Back from the results shows the phrase and filters. Change them and press **Search** to rerun. **Reset filters** keeps the phrase. **Clear search** removes the phrase, filters, position and cached results. Touch readers show filters as buttons, while Classic uses a list.

- Select the whole Bible, a testament, the Deuterocanon, the current book or several books. Use **Apply** to confirm the book grid.
- Choose all words, any word or an exact phrase, then choose exact or partial words.
- **More filters** controls letter case, accents, up to 32 excluded words separated by spaces or commas, result order and page size (1–100). With **All words**, set the distance from 0 to 100 words or clear it for any distance.
- Turn pages with the usual arrows, buttons or swipes. The footer shows the current range and the result count when the service provides it. The three most recent batches stay in memory. The last phrase, filters and online position are saved privately so an app restart can restore them when you open Search.
- Search sends the phrase, translation and selected filters to the service. Each keyboard field accepts up to 256 UTF-8 bytes. Local character folding and ranking can differ from the service. Offline **Best match** rescans the selected chapters for each page to keep memory use low.

Choose **Share** on a verse, then the verse itself, a range endpoint or individual verses in that chapter. The reader makes a QR code offline. Scanning it opens the passage on a phone, for example [Hebrews 7:4–5](https://getbible.life/kjv/Hebrews/7/4-5). Only the public reference and translation appear in the link.

## Daily Scripture and the sleep screen

- **Open today’s Scripture** uses the selected Bible. The [daily feed](https://github.com/trueChristian/daily-scripture) supplies the reference and date. The text, local book name and exact verse IDs come from [getBible v2](https://getbible.net/api/bible/v2/). A missing passage in an edition cannot be silently replaced by text from another edition.
- Choose **Set as favorite** on a verse. Under **Settings → Sleep screen → Show on sleep screen**, choose **Daily verse** or **Favorite verse**. Favorites keep their original text and translation even if the book is later removed. Neither notes nor bookmark details appear on the sleep screen.
- **Preview** uses the actual lock renderer. Tap or press Back to return. **Enable** requests system confirmation. **Disable** returns control to the previous system choice. The dedicated sleep screen works when locking from GetBible, other InkApps or the home screen. The built-in EPUB/TXT reader uses a separate cover, which GetBible leaves untouched. The widget’s `lock: false` hides the reading position on a locked Dynamic Desk and does not disable the dedicated sleep screen.
- The local date chooses one of three monochrome scenes, the Sea of Galilee, Bethlehem or the Mount of Olives. The same scene can recur on consecutive days. Each has a portrait and a landscape composition with the getBible.life signature built into the artwork.
- Daily mode checks the device date on each permitted wake. The firmware schedules checks hourly where supported. A current reading needs no network. After a failure the locked reader can retry in the next four-hour window. A new date or edition starts a fresh attempt. The firmware can defer connections, including at low battery. Offline and Favorite modes make no sleep-screen requests.
- The date shown belongs to the saved reading. If a refresh fails, a crossed-out Wi-Fi symbol accompanies the previous reading. Today’s saved KJV reference can also locate the passage in a downloaded translation without a network connection. The bundled John 3:16 fallback has no daily date. A long daily passage can show its first complete verse with the corresponding reference.

## Downloads and privacy

Use **Downloads → Download translation** to save the selected Bible for offline reading. **Download book** saves just the current book. The card stores book and chapter lists, chapter text and the selected edition’s notice. Without Wi-Fi you can reopen the app, browse, search saved chapters and read without changing any settings. If only individual chapters were saved, the reader can build the missing navigation lists from those chapters.

**Books and chapters** checks the card first. If the book list is missing, getBible asks XTApp to join a saved Wi-Fi network and retrieve it. Selecting an unsaved book downloads the whole book and opens its chapter grid. You can then read any of its chapters offline. For a partially saved book with a chapter list, saved chapters open immediately. Selecting a missing chapter fills in the book. If the service cannot deliver a whole book in one response, the reader falls back to the chapter list and saves chapters as you open them.

While connecting, the loading screen shows **Wi-Fi**. Press Back to cancel and keep your place. If the connection fails, press OK on **Try again** or tap it to repeat the same request. When only saved entries are available, you can still select them or retry from the list. The reader needs a Wi-Fi network saved in the device settings. With **Offline** enabled, it makes no automatic requests. Choose **Online** to enable network access and retry.

Page turns and links fetch only the lists and chapters they need. Saved pages and routine update checks do not wake a sleeping radio. To browse just what is on the card, open **Downloads → Saved chapters**.

Keep the app in the foreground while the transfer runs. Back stops it. Run the same command again to resume. **Saved chapters** lists the local material. **Offline** blocks network requests and **Online** permits them again. Removing a translation's downloaded text preserves personal entries.

The XTApp network API can save at most 8 MiB in one response. A one-byte range request checks the translation's uncompressed size. When the whole edition fits, the reader downloads it in one file. Larger editions and unknown sizes use the book endpoints. A book that cannot be downloaded as one file can fall back to individual chapters. An interrupted connection is retried twice with backoff. A failed card write stops the operation so the user can check available storage.

The importer reads 32 KiB at a time and stores verse numbers and text with a checksummed index per translation. New v2 downloads use separate files. Older preview data remains available as an offline fallback. The v2 KJV sample contained 8,862,703 source bytes and used about 4.6 MiB on the card after importing 66 books. The full file exceeds the host limit, so the reader retrieves those books individually. Allow extra card space for the temporary response during download.

With a valid clock, the first connected foreground Bible request after seven days checks the compact v2 translation index. An unchanged translation hash ends the check. A changed hash triggers a comparison of book hashes when that translation is used. For individually saved chapters, the reader compares chapter hashes within changed books. Bulk v2 files omit chapter hashes, so a changed bulk book is fetched once and identical chapter data is reused. Repeating **Download translation** also checks the remaining books and fills gaps. Public bookmarks check their own small index weekly when opened.

The published hashes identify revisions. A local CRC checks each stored record when read. A failed check leaves the saved text available. Disconnected readers skip revision checks, and saved text has no expiry date.

- Public chapter, catalogue and dictionary index files live in the app’s card directory. The app uses private storage for notes, bookmarks, daily readings and the most recent 96 study answers. For dictionaries and commentaries without a full download, only recently opened answers are available offline.
- Scripture requests identify the requested edition and reference. Study requests go to the [dictionaries](https://dictionaries.getbible.net) and [commentaries](https://commentaries.getbible.net) services. The [Bookmarks API](https://bookmarks.getbible.net/v1/) supplies public topics and translated names. Topic searches, personal bookmarks and notes stay on the reader. Private app storage is not an encrypted backup.

## Fonts and interface languages

**Settings → Font** shows the current reading font beside **Text size** and opens the device’s font settings. XTApp chooses the first compatible font from the selected Apps font and the reader’s body font. It controls the installed-font list, so GetBible cannot filter that list or pick another file by name.

For Korean, open **Menu → Translations → More translations** and select **Korean**. GetBible downloads [Nanum Gothic Regular](https://raw.githubusercontent.com/getbible/xtapp/5545555e88d265b73726c4ea48da66fd29a0907f/fonts/nanum/NanumGothic-Regular.ttf) if needed. When prompted, open **Font** and select `NanumGothic-Regular.ttf`. XTApp requires you to confirm the font in its own settings. If Korean already appears in the main list, select it there. Studio’s default MiSans lacks Hangul. To test with a custom font in Studio, upload the same file in the preview settings.

**Menu → Translations** tests representative letters from each edition at the sizes used by the controls, headings and Scripture. Basic Latin can use the built-in system fonts. Other scripts require a matching TrueType font. The check runs locally for both fresh and cached lists. It cannot guarantee every rare character or complex text layout.

If the saved Bible’s font is missing, getBible opens today’s KJV passage or the bundled John 3 without prompting for a download. Restore the font and reopen the app to resume the original verse. Navigating in KJV or choosing another Bible replaces the saved position.

The selected translation's language code chooses the interface, including dialogs, prompts, reading controls and error messages. The language map is bundled for offline startup. Scripture, source names, license text and personal content keep their original wording.

The 52 translated packs contain 150 labels each, following [getbible/app](https://github.com/getbible/app/blob/b1ed703375643c84dcdf840401a75d9cbc55f078/docs/LOCALIZATION.md). Some historical codes share a modern language. The reference app's 16 untranslated codes use English. Translations are machine-assisted and need native-speaker review.

### On-demand fonts

The [font collection](fonts) contains 11 TrueType files and their licences. The [download catalogue](app/data/fonts.json) maps them to 51 language codes. Only the catalogue ships with the reader. **More translations** and translation search show editions that need a font and the download size. Selecting one downloads its font from a pinned revision of this repository. After verification, open **Font** and choose the displayed filename in XTApp. GetBible checks the new font and returns to the selected passage. Cancelling the picker keeps the previous edition. A matching copy on the card works offline.

Before starting a transfer, the reader checks whether it can write to **Fonts**. The Studio preview can expose a readable folder and return `not_supported` on writes. In that case, GetBible shows the filename and setup instructions. Select **Download font** to display a QR code for the pinned file. In Studio, use the preview gear to upload the TTF. The SDK does not let an app assign a system font.

The reader stages each transfer in its own card folder. Allow space for both the temporary file and the installed font. If the connection drops or times out before the file is saved, the reader retries in 96 KiB ranges. A full card or an offline reader does not trigger another transfer. The reader verifies the length and the SHA-256 digest of the ordered binary SHA-256 hashes of successive 64 KiB blocks. It checks each block again while copying to the shared **Fonts** folder. A different file with the same name stays intact.

To add fonts, commit the redistributable TrueType files, their licences and `fonts/languages.json` under the repository’s top-level `fonts/` directory. The mapping uses paths relative to that directory as keys and arrays of GetBible language codes as values. Check glyph coverage against the Scripture and interface text before assigning a language. Keep the font commit accessible on GitHub.

Run `node scripts/fonts.mjs HEAD` at that revision and commit the generated index and manifest together. Run `node scripts/fonts.mjs --check` to verify the index against the checked-out fonts, even in a shallow clone. For a historical check, pass the original font commit before `--check`. Builds without an index omit the download options and shared-folder permission.

XTApp currently rejects right-to-left text even with a suitable font. The reader filters the v2 catalogue by its `direction` column before saving the list. It also checks older offline lists and saved references, which can lack direction information. A hidden sleep favourite falls back to the daily verse. Existing downloads, notes and bookmarks are preserved. A note from a hidden edition opens its passage in the current Bible. The two Coptic editions use English controls because their interface pack uses Arabic.

### SDK follow-up for right-to-left Scripture

**Revisit when XTApp supports bidirectional layout and script shaping.** The XTApp 2.42.1 contract still rejects right-to-left text during font selection, measurement, layout and drawing. Installing a font alone cannot restore these editions.

| Language | Editions currently hidden |
| --- | --- |
| Hebrew | Aleppo Codex (`aleppo`), OT Westminster Leningrad Codex (`codex`), Hebrew Modern (`modernhebrew`) |
| Arabic | Smith and Van Dyke (`arabicsv`) |
| Dari | Dari Translation (`dari`) |
| Syriac | Peshitta NT (`peshitta`) |

When the SDK changes, check [edition filtering](app/domain/edition.lua), [interface language selection](app/domain/i18n.lua), [font coverage](app/domain/fonts.lua) and [text layout](app/view.lua) together. Gate support by device capability so older readers keep working. Refresh previously filtered catalogues without clearing downloads, notes or bookmarks.

Extend [direction tests](tests/direction.lua) and [font tests](tests/fonts.lua). On a button reader and a touchscreen, verify joined letters, vowel marks, mixed verse numbers and punctuation, line wrapping, selection, search results and sleep-screen references. Check both fresh and offline sessions with a reader fluent in each language before enabling it.

To verify regenerated packs, supply the matching Flutter source checkout. Omit the final flag to regenerate them.

```sh
node scripts/locales.mjs ../app --check
```

## Test, preview and distribute

Install Lua 5.5, Node.js, Bash, jq, zip, unzip and coreutils. The offline tests use the public lifecycle with a simulated host. CI builds Lua 5.5.0 with 32-bit integer and float widths and runs the same suite.

```sh
bash scripts/check.sh
```

GitHub Actions runs on pull requests, pushes to main and manual dispatches. It publishes a **getbible-studio-source** artifact containing the checked Studio source ZIP and its SHA-256 checksum. The ZIP has the manifest at its root. This is source for Studio. Device installation and signing are managed by Studio.

To preview locally, install the [official Studio MCP](https://github.com/linchuanXu/xtapp-studio-mcp-intl) and use Node.js with the configured Codex profile. Alternatively, set XTAPP_MCP_DIR to the installed plugin directory containing mcp/server.bundle.mjs.

```sh
node scripts/studio.mjs x4_pro
```

Other targets are x4_classic, x4_neo and x6. If prompted, open the private Studio URL and sign in, keep the tab open, then run the command again. Keep session links and credentials out of Git and CI logs.

### Keeping the repository and Studio in sync

Use the same checkout and linked Studio tab for each revision. Before editing an existing project, run `node scripts/studio.mjs --check`. This compares the local files with Studio without starting a preview. It reports missing or changed files and imports Studio-only additions for review. Existing local files are preserved. Resolve any differences before pushing a new preview.

After editing, test and sync the same revision with `node scripts/studio.mjs x4_pro` or the chosen device. The command checks every source file and image against Studio and fails on differences. After pushing the branch, check that `git status --short -- app` is empty and `git diff HEAD @{upstream} -- app` shows no changes. Keep edits made in Studio in the same branch by pulling them before the next sync.

The Studio integration requires a signed-in author session. Use **Save** in Studio to persist the cloud project. Before submitting a store release, verify the listing and media, push to a physical device for self-testing, check sleep and wake with Wi-Fi disabled and enabled, and submit through Studio's review flow. CI stops at the source artifact.

### Store artwork

The [512 × 512 store icon](store/getbible-store-icon.png) and [1200 × 675 cover](store/getbible-store-cover.png) adapt the official GetBible book, Holy Bible and waterfront imagery supplied by the project. The book and landscape were restored and staged with AI assistance. The cover uses the original GetBible.net wordmark and tagline. Its count of 111 Bible translations reflects the left-to-right editions in the [v2 catalogue](https://api.getbible.net/v2/translations.txt) when the cover was made. The number visible on a reader depends on its fonts. The colour images stay outside the app archive. The reader and dashboard keep the monochrome open Bible. The large launcher icon uses the Holy Bible artwork from Studio.

With the linked preview running, use `node scripts/studio.mjs --store-media` to verify the project and replace the two images in the Studio listing draft. This explicit command leaves screenshots, listing text and device icons unchanged. Review the images in Studio and save the project. Store submission is a separate step.

## Sources and notices

GetBible XTApp and the GetBible APIs © [True Christian Church](https://truechristian.church/). The GetBible XTApp source code is released under the [Apache License 2.0](LICENSE).

The interface resources derived from getbible/app carry their upstream [GPLv3](app/data/gpl-3.txt) terms. The [project credits](app/data/credits.txt) describe the SWORD integration and identify the getBible.life artwork. Each translation and study module retains its own distribution terms. The [bundled excerpt notice](app/data/john3-notice.json) accompanies the starter chapter.

Open **Translations → select an edition → Translation details** to read that module’s license, attribution, source, version and date. The original notices can include restrictions. A blank license is explicitly marked as unspecified. The reader browses the compact v2 `translations.txt` index. After opening an edition, the reader caches its notice in the background. Viewing details and downloading a book or Bible also check for the notice. If needed, the reader requests the last 16 KiB of that edition for its distribution fields. If the server does not support ranges or the metadata layout changes, it streams the [JSON catalogue](https://api.getbible.net/v2/translations.json) and extracts only the chosen record. If a newer notice cannot be fetched, the last saved copy stays available offline and is labelled **Saved locally**. The JSON helper under tests is MIT-licensed and excluded from the Studio package.

To reproduce the starter chapter, its notice, fallback book names and the language map from v2, run the following commands from the repository root and review the resulting changes.

```sh
set -eo pipefail
curl -fsSL https://api.getbible.net/v2/kjv/43/3.json | jq -ce -f scripts/chapter.jq > app/data/john3.json
curl -fsSL https://api.getbible.net/v2/kjv/books.json | jq -ce '[.[] | .name]' > app/data/book-names.json
catalogue=$(mktemp)
trap 'rm -f "$catalogue"' EXIT
curl -fsSL https://api.getbible.net/v2/translations.json > "$catalogue"
jq -ce 'map_values(.lang)' "$catalogue" > app/data/languages.json
jq -ce '.kjv | {license:.distribution_license, about:.distribution_about, source:.distribution_source, version:.distribution_version, date:.distribution_version_date, sha}' "$catalogue" > app/data/john3-notice.json
```
