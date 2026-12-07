# 005 — File ids

- **Status:** Accepted for P1a
- **Date:** 2026-12-07
- **Scope:** What `FileEntry.id` is, and what keys the thumbnail caches on both sides.

## Decision

`id` is opaque to the Mac. The phone issues two kinds:

| Entry | Id | Survives rename/move |
|---|---|---|
| File indexed by MediaStore | `m:<hash of MediaStore.getVersion>:<_id>` | Yes |
| Directory, or file MediaStore does not index (`.nomedia`, not yet scanned) | Absolute path | No |

Caches stay keyed by `(deviceId, fileId, thumbVersion, size)` with `thumbVersion` = mtime + size, so a
renamed or moved indexed file is a cache hit on the Mac and on the phone.

Verified on SM-S911B (Android 17): `_id` is unchanged after a file rename, a move between folders and a
rename of the parent folder (all via the shell through FUSE).

## Rules

- Every use of an index id looks the path up again; remembered paths are never trusted (a later delete or
  rename could leave a different file at that path).
- The looked-up path goes through the same root-confinement check as a path id.
- Directory navigation uses path ids, so folder ids can be used as paths by the phone only.

## Tradeoffs

- Moving a file onto a path whose old index row still exists can give it that row's id (seen once on the
  device). `thumbVersion` prevents a wrong thumbnail unless mtime and size also match; cost is one refetch.
- Files written without a media scan (for example `adb push`) have path ids until MediaStore indexes them.
- Path-id files are refetched after a rename (one thumbnail each). Content hashing would fix it but costs a
  full read per file; 004 already plans lazy hashes for duplicate detection, which could serve as ids later.
- A file listed before MediaStore indexes it has a path id first and an index id afterwards: one refetch.
- If MediaStore's database is rebuilt, the version hash changes and every thumbnail is refetched.
- One MediaStore primary-key query per id use (thumbnail, stat, download).
