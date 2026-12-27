"""CSV writing for the files that come out of other people's recordings (review and evidence files).

A text cell that starts with ``=``, ``+``, ``-``, ``@``, a tab or a carriage return would run as a formula when
the file is opened in a spreadsheet, so it gets a ``'`` in front. Numbers are not touched. The shipped CSVs and their
generators use ``_csvout.write_csv`` directly and are not affected.
"""
from pathlib import Path

from _csvout import write_csv

FORMULA_STARTS = ("=", "+", "-", "@", "\t", "\r")


def _is_number(text: str) -> bool:
    if text != text.strip():
        return False  # float() would take " 5" for a number, a spreadsheet may take "\t=x" for a formula
    try:
        float(text)
    except ValueError:
        return False
    return True


def safe_cell(value: object) -> object:
    """The cell as it is written: a text that a spreadsheet would read as a formula gets a leading quote."""
    if isinstance(value, str) and value.startswith(FORMULA_STARTS) and not _is_number(value):
        return "'" + value
    return value


def write_safe_csv(path: Path, comments: list[str], columns: tuple[str, ...], rows: list[tuple]) -> None:
    write_csv(path, comments, columns, [tuple(safe_cell(cell) for cell in row) for row in rows])
