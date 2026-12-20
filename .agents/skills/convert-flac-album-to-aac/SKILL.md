---
name: convert-flac-album-to-aac
description: Convert a downloaded FLAC album to a clean AAC-LC M4A album in the user's Music AAC library, repairing metadata and artwork when needed.
disable-model-invocation: true
---

# Convert a FLAC album to AAC

Convert a lossless album into `${HOME}/Music AAC` without modifying or deleting the source.

## Prepare

1. Locate the FLAC album in `${HOME}/Soulseek Downloads` or `${HOME}/Downloads`.
2. Inspect tags, track order, disc structure, and artwork (check `${HOME}/Music AAC` only to resolve a naming convention).
3. Research metadata only if missing, contradictory, or suspicious (release IDs, MusicBrainz, Cover Art Archive, official label). Ask before proceeding if uncertainty affects the release, tracklist, or credits.
4. Use a square front cover (>=1000x1000 preferred; don't upscale poor art when a better source exists).

Conventions:
- Dir: `Album Artist - Album` · File: `01 - Title.m4a` · Audio: AAC-LC 256 kb/s M4A
- Tags: title, artist, album artist, album, release date, genre, track total, disc total; keep verified featured-artist and composer credits.
- Never overwrite an existing final or `.tmp` directory. Single-disc only — stop on multi-disc releases.

## Convert

Stage as `Album Artist - Album.tmp`:

```sh
scripts/transcode_album.sh \
  SOURCE_DIR TEMP_OUTPUT_DIR COVER_FILE \
  ALBUM_ARTIST ALBUM RELEASE_DATE GENRE [TRACK_METADATA_JSON]
```

Omit `TRACK_METADATA_JSON` if source title/artist/track/composer tags are clean; otherwise pass one object per source file (`{"source", "track", "title", "artist", "composer"}` — empty `composer` only when verified absent). The helper encodes, decodes to verify, and checks track count.

## Finish

Before renaming `.tmp` to final, verify with `ffprobe`:
- track counts match; every output is AAC-LC with the intended cover;
- durations within 0.10s of source; filenames and required tags correct; only intended `.m4a` files present.

Rename only after all checks pass. Report final path, track count, repaired metadata, validation result, and that the source is untouched.
