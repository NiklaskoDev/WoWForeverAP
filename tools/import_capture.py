"""Turns the WoWForeverAP Recorder's recording (and old /wfap capture data) into review files and a comparison.

    python tools/import_capture.py <SavedVariables file or WoW folder> [more ...] [--out data_capture]

Input: WTF/Account/<account>/SavedVariables/WoWForeverAP_Recorder.lua (the Recorder addon) and the old
WoWForeverAP.lua with a ``capture`` table (the removed /wfap capture mode). A folder is searched for both; a file is
read by the variable it assigns.

Everything is written into --out and nothing into the apworld:
- zones.csv, quests.csv, encounters.csv, discoveries.csv, instances.csv, professions.csv, recipes.csv and
  recipe_sources.csv in the shipped schemas, so rows can be copied over after a check. Guesses are named in each
  file's header comment.
- evidence_*.csv: every recorded field, and sources.csv: what each source reported.
- compare_report.txt: what the recording confirms, contradicts or adds against the shipped CSVs.
Only English (enUS) recordings fill name columns; other names stay in the evidence files' name_local column.
See docs/plans/027-data-recorder-addon.md.
"""
import argparse
import sys
from collections.abc import Iterable
from pathlib import Path

from _apworld import ROOT, apworld_module
from _recorder import RecorderError, build_summary, merge, read_inputs
from _recorder_compare import write_compare_report
from _recorder_evidence import write_evidence_files
from _recorder_review import build_rows, counts, write_review_files

data_loader = apworld_module("data_loader")

DEFAULT_OUT = ROOT / "data_capture"
CaptureError = RecorderError


def import_recording(paths: Iterable[Path], out_dir: Path) -> tuple[list[str], list[str]]:
    """Write every output file for the inputs into ``out_dir``. Returns (summary lines, warnings)."""
    merged = merge(read_inputs(paths))
    game_data = data_loader.load_game_data()
    rows = build_rows(merged, game_data)
    warnings = write_review_files(rows, out_dir)
    write_evidence_files(merged, rows, out_dir)
    write_compare_report(merged, rows, game_data, out_dir)
    summary = [f"{counts(rows)} written to {out_dir}", build_summary(merged)]
    return summary, merged.warnings + warnings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("paths", nargs="+", type=Path, help="SavedVariables file(s) or WoW folder(s)")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT, help="output folder (default: data_capture/)")
    args = parser.parse_args(argv)
    try:
        summary, warnings = import_recording(args.paths, args.out)
    except RecorderError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print("\n".join(summary))
    for warning in warnings:
        print(f"warning: {warning}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
