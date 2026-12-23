#!/usr/bin/env python3
"""
Post-process the async FIFO regression.

Reads   logs/<scenario>.log   (testbench console output)
        logs/<scenario>.csv   (time_ns, occupancy, wfull, rempty)
Writes  docs/results.md       (regression summary table)
        docs/occupancy.png    (FIFO fill level over time, one panel per scenario)

Usage:  make regress && make plots        (or: python3 scripts/plot_results.py)
Only the standard library is required for the table; matplotlib for the figure.
"""
import csv
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOGS = ROOT / "logs"
DOCS = ROOT / "docs"

RE_HEADER = re.compile(
    r"DEPTH=(\d+) WIDTH=(\d+) \| wclk=([\d.]+)ns rclk=([\d.]+)ns \| "
    r"wprob=(\d+)% rprob=(\d+)%"
)
RE_WORDS = re.compile(r"words written=(\d+)\s+words read=(\d+)\s+max occupancy=(\d+)/(\d+)")
RE_REJ = re.compile(r"writes rejected on full=(\d+)\s+reads rejected on empty=(\d+)")
RE_GRAY = re.compile(r"gray-code pointer checks=(\d+)")
RE_RESULT = re.compile(r"RESULT: (PASS|FAIL[^\n]*)")


def parse_log(path: Path):
    """Return a dict of facts from one testbench log, or None if unusable."""
    text = path.read_text()
    h, w, r, g, res = (RE_HEADER.search(text), RE_WORDS.search(text),
                       RE_REJ.search(text), RE_GRAY.search(text),
                       RE_RESULT.search(text))
    if not (h and res):
        return None
    wclk, rclk = float(h.group(3)), float(h.group(4))
    return {
        "name": path.stem,
        "depth": int(h.group(1)),
        "width": int(h.group(2)),
        "wclk_ns": wclk,
        "rclk_ns": rclk,
        "ratio": wclk / rclk,
        "wprob": int(h.group(5)),
        "rprob": int(h.group(6)),
        "written": int(w.group(1)) if w else 0,
        "read": int(w.group(2)) if w else 0,
        "max_occ": int(w.group(3)) if w else 0,
        "rej_full": int(r.group(1)) if r else 0,
        "rej_empty": int(r.group(2)) if r else 0,
        "gray_checks": int(g.group(1)) if g else 0,
        "result": res.group(1),
    }


def write_table(rows):
    DOCS.mkdir(exist_ok=True)
    lines = [
        "# Regression results",
        "",
        "| Scenario | wclk (ns) | rclk (ns) | wclk/rclk | Write % | Read % | Words | "
        "Max occupancy | Rejected (full / empty) | Gray checks | Result |",
        "|---|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(
            f"| {r['name']} | {r['wclk_ns']:g} | {r['rclk_ns']:g} | {r['ratio']:.2f} | "
            f"{r['wprob']} | {r['rprob']} | {r['written']} | {r['max_occ']}/{r['depth']} | "
            f"{r['rej_full']} / {r['rej_empty']} | {r['gray_checks']} | {r['result']} |"
        )
    passed = sum(1 for r in rows if r["result"] == "PASS")
    lines += ["", f"**{passed} of {len(rows)} scenarios passed.**", ""]
    out = DOCS / "results.md"
    out.write_text("\n".join(lines))
    print(f"wrote {out.relative_to(ROOT)}")
    print("\n".join(lines))


def load_csv(path: Path):
    t, occ = [], []
    with path.open() as f:
        for row in csv.DictReader(f):
            t.append(float(row["time_ns"]) / 1000.0)  # -> microseconds
            occ.append(int(row["occupancy"]))
    return t, occ


def plot(rows):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("matplotlib not installed - skipped figure (pip install matplotlib)")
        return

    rows = [r for r in rows if (LOGS / f"{r['name']}.csv").exists()]
    if not rows:
        print("no occupancy CSV files found - run 'make regress' first")
        return

    ncols = 2
    nrows = (len(rows) + ncols - 1) // ncols
    fig, axes = plt.subplots(nrows, ncols, figsize=(12, 2.6 * nrows), squeeze=False)

    for ax, r in zip(axes.flat, rows):
        t, occ = load_csv(LOGS / f"{r['name']}.csv")
        ax.step(t, occ, where="post", linewidth=0.8)
        ax.axhline(r["depth"], color="tab:red", linestyle="--", linewidth=0.8)
        ax.set_ylim(-0.5, r["depth"] * 1.15)
        ax.set_title(
            f"{r['name']}  (wclk {r['wclk_ns']:g} ns / rclk {r['rclk_ns']:g} ns, "
            f"write {r['wprob']}% / read {r['rprob']}%)",
            fontsize=9,
        )
        ax.set_ylabel("words in FIFO")
        ax.grid(alpha=0.3)
    for ax in axes.flat[len(rows):]:
        ax.axis("off")
    for ax in axes[-1]:
        ax.set_xlabel("time (µs)")

    fig.suptitle("Async FIFO occupancy over time (dashed line = depth)", fontsize=11)
    fig.tight_layout()
    DOCS.mkdir(exist_ok=True)
    out = DOCS / "occupancy.png"
    fig.savefig(out, dpi=150)
    print(f"wrote {out.relative_to(ROOT)}")


def main():
    logs = sorted(LOGS.glob("*.log"))
    rows = [r for r in (parse_log(p) for p in logs) if r]
    if not rows:
        print("no usable logs in logs/ - run 'make regress' first")
        return 1
    # keep the regression scenarios only (skip the one-off 'default' run if others exist)
    if len(rows) > 1:
        rows = [r for r in rows if r["name"] != "default"]
    rows.sort(key=lambda r: r["ratio"])  # fast reader ... fast writer
    write_table(rows)
    plot(rows)
    return 0 if all(r["result"] == "PASS" for r in rows) else 2


if __name__ == "__main__":
    sys.exit(main())