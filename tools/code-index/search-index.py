#!/usr/bin/env python3

from __future__ import annotations

import argparse
import re
import sqlite3
import sys
from dataclasses import dataclass
from pathlib import Path


@dataclass
class SearchResult:
    file_id: int
    path: str
    category: str
    extension: str
    line_count: int
    bm25_score: float
    adjusted_score: float


def parse_args() -> argparse.Namespace:
    script_path = Path(__file__).resolve()
    default_root = script_path.parents[2]

    parser = argparse.ArgumentParser(
        description="Search the TrinityCore code index."
    )
    parser.add_argument(
        "query",
        nargs="+",
        help="Words or identifiers to search for.",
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
        "--limit",
        type=int,
        default=25,
        help="Maximum files to return.",
    )
    parser.add_argument(
        "--snippets",
        type=int,
        default=3,
        help="Maximum matching lines shown per file.",
    )
    parser.add_argument(
        "--context",
        type=int,
        default=1,
        help="Lines of context surrounding each matching line.",
    )
    parser.add_argument(
        "--history",
        action="store_true",
        help="Include sql/old historical SQL results.",
    )
    parser.add_argument(
        "--category",
        action="append",
        help="Restrict to a category. Can be supplied more than once.",
    )
    parser.add_argument(
        "--extension",
        action="append",
        help="Restrict to an extension such as .cpp or .sql.",
    )
    return parser.parse_args()


def query_terms(raw_query: str) -> list[str]:
    return re.findall(r"[A-Za-z0-9_]+", raw_query)


def make_fts_query(terms: list[str]) -> str:
    escaped = []

    for term in terms:
        safe = term.replace('"', '""')
        escaped.append(f'"{safe}"*')

    return " OR ".join(escaped)


def adjusted_score(
    path: str,
    category: str,
    raw_query: str,
    terms: list[str],
    bm25_score: float,
) -> float:
    lowered_path = path.lower()
    basename = Path(path).name.lower()
    lowered_query = raw_query.lower()

    bonus = 0.0

    if lowered_query in basename:
        bonus += 100.0
    elif lowered_query in lowered_path:
        bonus += 70.0

    for term in terms:
        lowered_term = term.lower()

        if basename == lowered_term:
            bonus += 100.0
        elif basename.startswith(lowered_term):
            bonus += 40.0
        elif lowered_term in basename:
            bonus += 25.0
        elif lowered_term in lowered_path:
            bonus += 10.0

    category_bonus = {
        "source": 15.0,
        "current-sql": 10.0,
        "tests": 8.0,
        "configuration": 5.0,
        "documentation": 3.0,
        "tooling": 2.0,
        "project": 1.0,
        "historical-sql": -20.0,
    }.get(category, 0.0)

    # SQLite bm25 values are better when lower. Convert that into a bonus.
    bm25_bonus = max(-bm25_score, 0.0)

    return bonus + category_bonus + bm25_bonus


def broadened_match_terms(terms: list[str]) -> list[re.Pattern[str]]:
    patterns: list[re.Pattern[str]] = []

    for term in terms:
        candidates = {term}

        if len(term) > 3 and term.lower().endswith("s"):
            candidates.add(term[:-1])

        alternation = "|".join(
            re.escape(candidate)
            for candidate in sorted(candidates, key=len, reverse=True)
        )
        patterns.append(re.compile(alternation, re.IGNORECASE))

    return patterns


def matching_line_numbers(
    lines: list[str],
    patterns: list[re.Pattern[str]],
) -> list[int]:
    matches = []

    for index, line in enumerate(lines):
        if any(pattern.search(line) for pattern in patterns):
            matches.append(index)

    return matches


def choose_snippets(
    lines: list[str],
    match_indexes: list[int],
    maximum: int,
    context: int,
) -> list[tuple[int, int]]:
    ranges: list[tuple[int, int]] = []

    for index in match_indexes:
        start = max(0, index - context)
        end = min(len(lines), index + context + 1)

        if ranges and start <= ranges[-1][1]:
            previous_start, previous_end = ranges[-1]
            ranges[-1] = (previous_start, max(previous_end, end))
        else:
            ranges.append((start, end))

        if len(ranges) >= maximum:
            break

    return ranges


def print_file_snippets(
    root: Path,
    result: SearchResult,
    patterns: list[re.Pattern[str]],
    maximum: int,
    context: int,
) -> None:
    path = root / Path(result.path)

    try:
        text = path.read_text(encoding="utf-8-sig")
    except UnicodeDecodeError:
        text = path.read_text(encoding="cp1252", errors="replace")
    except OSError as error:
        print(f"    [Could not read file: {error}]")
        return

    lines = text.splitlines()
    matches = matching_line_numbers(lines, patterns)

    if not matches:
        print("    [Indexed match found, but no literal line match was located.]")
        return

    ranges = choose_snippets(lines, matches, maximum, context)

    for start, end in ranges:
        print(f"    --- lines {start + 1}-{end} ---")

        for index in range(start, end):
            marker = ">" if index in matches else " "
            clean_line = lines[index].replace("\t", "    ")
            print(f"    {marker} {index + 1:>6}: {clean_line}")


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    database_path = args.database.resolve()

    if not database_path.is_file():
        print(
            f"ERROR: Index database not found: {database_path}",
            file=sys.stderr,
        )
        print("Run build-index.py first.", file=sys.stderr)
        return 1

    raw_query = " ".join(args.query).strip()
    terms = query_terms(raw_query)

    if not terms:
        print("ERROR: Search query contained no searchable terms.", file=sys.stderr)
        return 1

    fts_query = make_fts_query(terms)
    connection = sqlite3.connect(database_path)

    where_clauses = ["file_fts MATCH ?"]
    parameters: list[object] = [fts_query]

    if not args.history:
        where_clauses.append("files.category <> 'historical-sql'")

    if args.category:
        placeholders = ",".join("?" for _ in args.category)
        where_clauses.append(f"files.category IN ({placeholders})")
        parameters.extend(args.category)

    if args.extension:
        normalized_extensions = [
            extension
            if extension.startswith(".")
            else f".{extension}"
            for extension in args.extension
        ]
        placeholders = ",".join("?" for _ in normalized_extensions)
        where_clauses.append(f"files.extension IN ({placeholders})")
        parameters.extend(normalized_extensions)

    # Pull a larger pool so path/category bonuses can rerank it.
    candidate_limit = max(args.limit * 8, 100)
    parameters.append(candidate_limit)

    sql = f"""
        SELECT
            files.id,
            files.path,
            files.category,
            files.extension,
            files.line_count,
            bm25(file_fts, 2.0, 1.0) AS rank
        FROM file_fts
        JOIN files ON files.id = file_fts.rowid
        WHERE {' AND '.join(where_clauses)}
        ORDER BY rank
        LIMIT ?
    """

    rows = connection.execute(sql, parameters).fetchall()

    results = [
        SearchResult(
            file_id=row[0],
            path=row[1],
            category=row[2],
            extension=row[3],
            line_count=row[4],
            bm25_score=float(row[5]),
            adjusted_score=adjusted_score(
                row[1],
                row[2],
                raw_query,
                terms,
                float(row[5]),
            ),
        )
        for row in rows
    ]

    results.sort(
        key=lambda result: (
            -result.adjusted_score,
            result.path.lower(),
        )
    )
    results = results[: args.limit]

    print("===== CODE INDEX SEARCH =====")
    print(f"Query:          {raw_query}")
    print(f"FTS expression: {fts_query}")
    print(f"History:        {'included' if args.history else 'excluded'}")
    print(f"Results:        {len(results)}")
    print()

    if not results:
        print("No matching files found.")
        connection.close()
        return 0

    patterns = broadened_match_terms(terms)
    current_category: str | None = None

    for position, result in enumerate(results, start=1):
        if result.category != current_category:
            current_category = result.category
            print()
            print(f"===== {current_category.upper()} =====")

        print()
        print(
            f"[{position}] {result.path} "
            f"({result.line_count:,} lines, score={result.adjusted_score:.2f})"
        )

        print_file_snippets(
            root=root,
            result=result,
            patterns=patterns,
            maximum=args.snippets,
            context=args.context,
        )

    connection.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
