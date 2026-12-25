# GetBible XTApp font pack

These 11 unmodified TrueType files are intended for the repository’s top-level fonts directory. Keep this directory outside the Studio app package. The reader only requests a file if the current device fonts fail its script check.

## Coverage

- Noto Sans covers Latin letters with diacritics, Greek and Cyrillic.
- Nanum Gothic covers Korean, Kosugi covers Japanese, and LXGW Neo XiHei covers Simplified and Traditional Chinese.
- Seven specialised Noto Sans fonts cover Armenian, Cherokee, Coptic, Gothic, Malayalam, Myanmar and Thai.

All 111 left-to-right editions in the current reader passed their representative character checks against the assigned fonts. Basic Latin uses the device’s built-in fonts. The mapping includes 51 language codes with at least one edition that may need a download. Right-to-left editions remain deferred.

The checks test representative glyphs. Complex shaping, punctuation fallback and actual display quality need testing on hardware. The device asks the reader to select a downloaded font in the system font list.

## Files

- languages.json maps relative paths to language codes for the XTApp font index generator.
- sources.json lists the original downloads, SHA-256 hashes, copyright metadata and licence files.
- SHA256SUMS covers the files in this directory. Run sha256sum -c SHA256SUMS here to verify them.
- Keep the licence files with the fonts. The original copyright metadata is preserved in each file.
