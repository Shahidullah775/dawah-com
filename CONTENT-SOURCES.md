# Content Source Register

Last reviewed: 2026-12-01  
Project: Dawah public Quran and Hadith publishing system

## Quran Arabic text — verified source

- **Source:** Tanzil Quran Text, Uthmani, Version 1.1
- **Publisher:** Tanzil Project
- **Source page:** https://tanzil.net/
- **Updates:** https://tanzil.net/updates/
- **License:** Creative Commons Attribution 3.0 (CC BY 3.0)
- **Copyright notice:** Copyright (C) 2007-2026 Tanzil Project.
- **Pinned file:** `tanzil-uthmani-1.1.txt`
- **SHA-256:** `ac0724796cbbda0f4801470fbbd11d0f3c5802067bae0493466d0128b0c667af`
- **UTF-8 byte length:** 1,334,737
- **Indexed verses:** 6,236
- **Storage:** The full source file and copyright block are retained in `private.dawah_tanzil_source`; the verse index is in `private.dawah_tanzil_reference`.

The QuranEnc API's Arabic field is not byte-for-byte identical to the Tanzil Uthmani file because the sources use different Uthmani orthographic conventions and Bismillah presentation. The QuranEnc Arabic field is retained as `source_arabic_text`/inside `raw_source` for audit only; it is not the Arabic text used for new publication.

Tanzil places the Bismillah with the first verse of each surah except Al-Fatihah and At-Tawbah. Dawah stores the complete original line unchanged in `tanzil_arabic_text`, and separates the Bismillah into `bismillah_text` for display above the verse. The remaining verse text is stored in `arabic_text`. Displaying the two parts together preserves the original words and order; no Arabic characters are rewritten or discarded. The special Bismillah forms in 95:1 and 97:1 are retained exactly.

Every Quran queue item must carry:
- `arabic_source_verified = true`
- a per-ayah Tanzil deep link in the form `https://tanzil.net/#<sura>:<ayah>` (official format documented at https://tanzil.net/docs/deep_links)
- a per-ayah Tanzil evidence URL
- `arabic_source_version = Uthmani 1.1`
- the pinned SHA-256 above

The publisher, card generator, and approval functions reject Quran items that do not match this pinned source. Arabic-source verification does **not** mean the Bengali translation has been human-reviewed; the separate human editorial approval remains required.

## Quran Bengali translation — approved source

- **Source:** QuranEnc.com
- **Translation:** Bengali translation by Dr. Abu Bakr Muhammad Zakaria
- **Translation key:** `bengali_zakaria`
- **Version:** `1.1.1`
- **Source page:** https://quranenc.com/bn/home

The user approved reuse of this translation on 2026-11-24, with source attribution and without changing the translation. Preserve the original wording, verse numbering, punctuation, and footnote markers such as `[১]` or `[2]`. Do not strip markers or leading verse numbers for cards or Facebook captions. The footnote explanations must remain available in the public record and in the Facebook comment sequence.

## Hadith Arabic and Bengali candidates — not cleared for publication

The current Hadith collector imports candidate editions from the Fawaz Ahmed Hadith API repository:

- Arabic editions: `ara-bukhari`, `ara-muslim`, `ara-tirmidhi`
- Bengali editions: `ben-bukhari`, `ben-muslim`, `ben-tirmidhi`
- Repository: https://github.com/fawazahmed0/hadith-api
- The repository declares Unlicense, but the underlying dataset provenance and redistribution rights have not been independently established.
- Bengali translator attribution is not established in the imported records, and the Arabic/Bengali edition numbering must be checked against an authoritative collection reference before use.

**Publication status:** zero Hadith staging records are approved. The current records are candidates only. Do not approve or publish Hadith until dataset-level rights, translator attribution, exact collection/number alignment, and scholar/editorial review are documented with evidence.

HadeethEnc may be evaluated as a separate candidate for selected Hadith translations, but its curated coverage is not a complete sequential replacement for the three collections and must not be paired by number without checking the exact Hadith.

## Public attribution requirements

For Quran Arabic, display a clear Tanzil Project attribution and a link to https://tanzil.net/. Include the copyright/version/license notice in the public source page and the Facebook post/comment attribution:

> Tanzil Quran Text (Uthmani, Version 1.1). Copyright (C) 2007-2026 Tanzil Project. License: CC BY 3.0.

The text may be redistributed verbatim under the stated license; do not alter the Arabic source text. Dawah's separate Bismillah display field is a presentation split only; the complete source line remains stored and the displayed sequence preserves the original text.

## Editorial and automation gates

- Source import is not publication approval.
- Quran Arabic source verification is automated against the pinned Tanzil file; Bengali translation, footnotes, and reference still require human review.
- Hadith rights and translation checks remain blocked pending evidence.
- The publishing worker only claims human-reviewed, approved items with the required source evidence.
- `automation_enabled` remains false until the Facebook publishing workflow is explicitly authorized for live use.
