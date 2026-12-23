#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
"""
Plot read depth from `samtools depth -a` output, one panel per contig.

Usage: plot_depth.py <sample_id> <depth.tsv>
"""
import sys

import matplotlib
matplotlib.use("Agg")  # non-interactive backend
import matplotlib.pyplot as plt


def read_depth(path):
    """Return {contig: (positions, depths)}, keeping contig order from the file."""
    data = {}
    with open(path) as handle:
        for line in handle:
            parts = line.rstrip("\n").split("\t")
            if len(parts) < 3:
                continue
            pos, depth = data.setdefault(parts[0], ([], []))
            pos.append(int(parts[1]))
            depth.append(int(parts[2]))
    return data


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    sample_id, depth_file = sys.argv[1], sys.argv[2]
    out = f"{sample_id}_depth_plot.png"
    data = read_depth(depth_file)

    if not data:
        print(f"Warning: no depth data in {depth_file}")
        fig, ax = plt.subplots(figsize=(12, 4))
        ax.text(0.5, 0.5, "No coverage data available", ha="center", va="center", fontsize=14)
        ax.set_title(f"Coverage Depth - {sample_id}", fontsize=16, fontweight="bold")
        ax.axis("off")
        fig.savefig(out, dpi=300, bbox_inches="tight")
        return

    n = len(data)
    fig, axes = plt.subplots(n, 1, figsize=(12, 4 * n), squeeze=False)
    for ax, (contig, (pos, depth)) in zip(axes[:, 0], data.items()):
        ax.plot(pos, depth, linewidth=0.8, color="#2E86AB", alpha=0.8)
        ax.fill_between(pos, depth, alpha=0.3, color="#2E86AB")
        ax.set_xlim(1, max(pos))
        ax.set_ylim(bottom=0)
        ax.set_xlabel("Position (bp)", fontsize=12, fontweight="bold")
        ax.set_ylabel("Coverage Depth", fontsize=12, fontweight="bold")
        ax.grid(True, alpha=0.3, linestyle="--")
        mean_depth = sum(depth) / len(depth)
        title = f"Coverage Depth - {sample_id}" + (f" - contig {contig}" if n > 1 else "")
        ax.set_title(title, fontsize=14, fontweight="bold")
        ax.text(0.02, 0.98,
                f"Length: {len(pos):,} bp | Mean: {mean_depth:.1f}x | Min: {min(depth)}x | Max: {max(depth)}x",
                transform=ax.transAxes, va="top", fontsize=10,
                bbox=dict(boxstyle="round", facecolor="wheat", alpha=0.5))
        print(f"{sample_id} contig {contig}: {len(pos)} positions, mean {mean_depth:.2f}x, max {max(depth)}x")

    fig.tight_layout()
    fig.savefig(out, dpi=300, bbox_inches="tight")
    print(f"Plot saved to: {out}")


if __name__ == "__main__":
    main()
