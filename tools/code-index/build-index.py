#!/usr/bin/env python3

from __future__ import annotations

import argparse
import hashlib
import os
import sqlite3
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable


INDEXABLE_EXTENSIONS = {
    ".c",
    ".cc",
    ".cpp",
    ".cxx",
    ".h",
    ".hh",
    ".hpp",
    ".hxx",
    ".sql",
    ".conf",
    ".dist",
    ".cmake",
    ".md",
    ".txt",
    ".json",
    ".yaml",
    ".yml",
    ".xml",
    ".ini",
    ".ps1",
    ".py",
    ".sh",
}

INDEXABLE_FILENAMES = {
    "CMakeLists.txt",
}

EXCLUDED_DIRECTORIES = {
    ".git",
    ".vs",
    "__pycache__",
    "bin",
    "build",
    "CMakeFiles",
    "Debug",
    "local-artifacts",
    "logs",
    "node_modules",
    "obj",
    "Release",
    "RelWithDebInfo",
}

MAX_FILE_SIZE_BYTES = 16 * 1024 * 1024


@dataclass(frozen=True)
class Candidate:
    absolute_path: Path
    relative_path: str
    category: str
    extension: str
    size: int
    mtime_ns: int


def parse_args() -> argparse.Namespace:
    script_path = Path(__file__).resolve()
    default_root = script_path.parents[2]

    parser = argparse.ArgumentParser(
        description="Build or incrementally update the TrinityCore code index."
    )
    parser.add_argument(
        "--root",
        type=Path,
        default=default_root,
        help=f"Repository root. Default: {default_root}",
    )
    parser.add_argument(
        "--database",
        type=Path,
        default=default_root
        / "local-artifacts"
        / "code-index"
        / "trinitycore-index.sqlite3",
        help="SQLite index location.",
    )
    parser.add_argument(
        "--rebuild",
        action="store_true",
        help="Delete and completely rebuild the index.",
    )
    parser.add_argument(
        "--progress-every",
        type=int,
        default=250,
        help="Print progress after this many candidate files.",
    )
    return parser.parse_args()


def normalize_relative_path(root: Path, path: Path) -> str:
    return path.relative_to(root).as_posix()


def classify(relative_path: str) -> str:
    lowered = relative_path.lower()

    if lowered.startswith("sql/old/"):
        return "historical-sql"
    if lowered.startswith("sql/"):
        return "current-sql"
    if lowered.startswith("src/"):
        return "source"
    if lowered.startswith("tests/") or "/tests/" in lowered:
        return "tests"
    if lowered.startswith("docs/") or lowered.endswith(".md"):
        return "documentation"
    if lowered.startswith("tools/"):
        return "tooling"
    if lowered.startswith("config"):
        return "configuration"

    return "project"


def iter_candidates(root: Path) -> Iterable[Candidate]:
    for directory, child_directories, filenames in os.walk(root):
        child_directories[:] = [
            name
            for name in child_directories
            if name not in EXCLUDED_DIRECTORIES
        ]

        directory_path = Path(directory)

        for filename in filenames:
            path = directory_path / filename

            if (
                path.suffix.lower() not in INDEXABLE_EXTENSIONS
                and filename not in INDEXABLE_FILENAMES
            ):
                continue

            try:
                stat = path.stat()
            except OSError as error:
                print(f"WARNING: Could not stat {path}: {error}", file=sys.stderr)
                continue

            if stat.st_size > MAX_FILE_SIZE_BYTES:
                print(
                    f"SKIP oversized file ({stat.st_size:,} bytes): {path}",
                    file=sys.stderr,
                )
                continue

            relative_path = normalize_relative_path(root, path)

            yield Candidate(
                absolute_path=path,
                relative_path=relative_path,
                category=classify(relative_path),
                extension=path.suffix.lower() or filename,
                size=stat.st_size,
                mtime_ns=stat.st_mtime_ns,
            )


def open_database(database_path: Path) -> sqlite3.Connection:
    database_path.parent.mkdir(parents=True, exist_ok=True)

    connection = sqlite3.connect(database_path)
    connection.execute("PRAGMA journal_mode = WAL")
    connection.execute("PRAGMA synchronous = NORMAL")
    connection.execute("PRAGMA temp_store = MEMORY")
    connection.execute("PRAGMA foreign_keys = ON")

    connection.executescript(
        """
        CREATE TABLE IF NOT EXISTS files
        (
            id          INTEGER PRIMARY KEY,
            path        TEXT NOT NULL UNIQUE,
            category    TEXT NOT NULL,
            extension   TEXT NOT NULL,
            size_bytes  INTEGER NOT NULL,
            mtime_ns    INTEGER NOT NULL,
            sha256      TEXT NOT NULL,
            line_count  INTEGER NOT NULL,
            indexed_at  TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
        );

        CREATE INDEX IF NOT EXISTS idx_files_category
            ON files(category);

        CREATE INDEX IF NOT EXISTS idx_files_extension
            ON files(extension);

        CREATE VIRTUAL TABLE IF NOT EXISTS file_fts USING fts5
        (
            path,
            content,
            tokenize = 'porter unicode61'
        );

        CREATE TABLE IF NOT EXISTS index_metadata
        (
            key   TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        """
    )

    return connection


def read_text(path: Path) -> str | None:
    raw = path.read_bytes()

    if b"\x00" in raw:
        return None

    for encoding in ("utf-8-sig", "utf-8", "cp1252"):
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            continue

    return raw.decode("utf-8", errors="replace")


def sha256_text(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def remove_missing_files(
    connection: sqlite3.Connection,
    candidate_paths: set[str],
) -> int:
    existing = connection.execute(
        "SELECT id, path FROM files"
    ).fetchall()

    removed = 0

    for file_id, path in existing:
        if path in candidate_paths:
            continue

        connection.execute(
            "DELETE FROM file_fts WHERE rowid = ?",
            (file_id,),
        )
        connection.execute(
            "DELETE FROM files WHERE id = ?",
            (file_id,),
        )
        removed += 1

    return removed


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    database_path = args.database.resolve()

    if not root.is_dir():
        print(f"ERROR: Repository root does not exist: {root}", file=sys.stderr)
        return 1

    if args.rebuild and database_path.exists():
        database_path.unlink()

    started = time.monotonic()
    connection = open_database(database_path)

    existing_rows = {
        path: (file_id, size_bytes, mtime_ns)
        for file_id, path, size_bytes, mtime_ns in connection.execute(
            "SELECT id, path, size_bytes, mtime_ns FROM files"
        )
    }

    candidates = list(iter_candidates(root))
    candidate_paths = {candidate.relative_path for candidate in candidates}

    added = 0
    updated = 0
    unchanged = 0
    skipped_binary = 0
    failed = 0

    print(f"Repository: {root}")
    print(f"Database:   {database_path}")
    print(f"Candidates: {len(candidates):,}")
    print()

    with connection:
        for position, candidate in enumerate(candidates, start=1):
            existing = existing_rows.get(candidate.relative_path)

            if (
                existing is not None
                and existing[1] == candidate.size
                and existing[2] == candidate.mtime_ns
            ):
                unchanged += 1
            else:
                try:
                    text = read_text(candidate.absolute_path)

                    if text is None:
                        skipped_binary += 1
                        continue

                    digest = sha256_text(text)
                    line_count = text.count("\n") + (1 if text else 0)

                    if existing is None:
                        cursor = connection.execute(
                            """
                            INSERT INTO files
                            (
                                path,
                                category,
                                extension,
                                size_bytes,
                                mtime_ns,
                                sha256,
                                line_count
                            )
                            VALUES (?, ?, ?, ?, ?, ?, ?)
                            """,
                            (
                                candidate.relative_path,
                                candidate.category,
                                candidate.extension,
                                candidate.size,
                                candidate.mtime_ns,
                                digest,
                                line_count,
                            ),
                        )
                        file_id = int(cursor.lastrowid)
                        added += 1
                    else:
                        file_id = int(existing[0])

                        connection.execute(
                            """
                            UPDATE files
                            SET category   = ?,
                                extension  = ?,
                                size_bytes = ?,
                                mtime_ns   = ?,
                                sha256     = ?,
                                line_count = ?,
                                indexed_at = CURRENT_TIMESTAMP
                            WHERE id = ?
                            """,
                            (
                                candidate.category,
                                candidate.extension,
                                candidate.size,
                                candidate.mtime_ns,
                                digest,
                                line_count,
                                file_id,
                            ),
                        )

                        connection.execute(
                            "DELETE FROM file_fts WHERE rowid = ?",
                            (file_id,),
                        )
                        updated += 1

                    connection.execute(
                        """
                        INSERT INTO file_fts(rowid, path, content)
                        VALUES (?, ?, ?)
                        """,
                        (
                            file_id,
                            candidate.relative_path,
                            text,
                        ),
                    )
                except Exception as error:
                    failed += 1
                    print(
                        f"ERROR indexing {candidate.relative_path}: {error}",
                        file=sys.stderr,
                    )

            if (
                args.progress_every > 0
                and position % args.progress_every == 0
            ):
                elapsed = time.monotonic() - started
                print(
                    f"[{position:>6,}/{len(candidates):,}] "
                    f"added={added:,} updated={updated:,} "
                    f"unchanged={unchanged:,} elapsed={elapsed:,.1f}s"
                )

        removed = remove_missing_files(connection, candidate_paths)

        connection.execute(
            """
            INSERT INTO index_metadata(key, value)
            VALUES ('repository_root', ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """,
            (str(root),),
        )
        connection.execute(
            """
            INSERT INTO index_metadata(key, value)
            VALUES ('last_build_epoch', ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """,
            (str(time.time()),),
        )

    connection.execute("INSERT INTO file_fts(file_fts) VALUES ('optimize')")
    connection.commit()

    elapsed = time.monotonic() - started
    database_size = database_path.stat().st_size

    print()
    print("===== INDEX BUILD COMPLETE =====")
    print(f"Added:          {added:,}")
    print(f"Updated:        {updated:,}")
    print(f"Unchanged:      {unchanged:,}")
    print(f"Removed:        {removed:,}")
    print(f"Binary skipped: {skipped_binary:,}")
    print(f"Failures:       {failed:,}")
    print(f"Elapsed:        {elapsed:,.1f} seconds")
    print(f"Database size:  {database_size / (1024 * 1024):,.1f} MiB")

    category_rows = connection.execute(
        """
        SELECT category, COUNT(*)
        FROM files
        GROUP BY category
        ORDER BY COUNT(*) DESC, category
        """
    ).fetchall()

    print()
    print("===== FILES BY CATEGORY =====")
    for category, count in category_rows:
        print(f"{category:<20} {count:>8,}")

    connection.close()
    return 0 if failed == 0 else 2


if __name__ == "__main__":
    raise SystemExit(main())
