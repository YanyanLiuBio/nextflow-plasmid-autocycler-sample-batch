#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
"""
Summarise how each assembler performed on each read subset.

Per sample (run inside the AUTOCYCLER task):
  assembler_summary.py sample --sample ID --assemblies DIR --expected_size N \
      [--consensus consensus.fasta] --out ID_assemblers.csv

Per run (combine all samples):
  assembler_summary.py aggregate --detail RUN_assembler_detail.csv \
      --summary RUN_assembler_summary.csv  sample1.csv sample2.csv ...

Each input assembly (assemblies/<assembler>_<subset>.fasta) is compared with
every contig of the Autocycler consensus. Each assembled contig is first
assigned to the consensus contig it most resembles; then, for each consensus
contig, the best of its assigned contigs is classified as:

  complete   shares >= 80% of the consensus contig's 15-mers and is 95-105% of its length
  oversized  shares >= 80% of the 15-mers but is > 105% of the length
             (unclipped start-end overlap, or a doubled/concatemer contig)
  partial    shares 20-80% of the 15-mers, or >= 80% but is < 95% of the length
             (fragmented or truncated)
  missing    shares < 20% of the 15-mers

The assembly's overall result is the worst result over all consensus contigs,
or 'failed' if the assembler produced no output. The k-mer thresholds allow
for the small error rate of a single unpolished assembly (k=15 so that a 0.5%
error rate still leaves ~93% of k-mers intact).

The consensus is built from these same assemblies, so this measures how well
each assembler agrees with the consensus, not with the true sequence. When no
consensus exists (Autocycler failed), only contig lengths are reported and the
result is 'no_consensus'.
"""
import argparse
import csv
import os
import re
import sys
from collections import OrderedDict, defaultdict

K = 15
COMPLETE_SHARE = 0.80
MISSING_SHARE = 0.20
LEN_LOW, LEN_HIGH = 0.95, 1.05
RANK = {"complete": 0, "oversized": 1, "partial": 2, "missing": 3, "failed": 4, "no_consensus": 5}
COMPLEMENT = str.maketrans("ACGTacgt", "TGCAtgca")

DETAIL_FIELDS = ["sample_id", "assembler", "subset", "job_exit", "runtime_s", "result",
                 "plasmids_complete", "n_contigs", "n_marked_circular", "contig_lengths",
                 "expected_size", "detail"]
SUMMARY_FIELDS = ["assembler", "assemblies", "complete", "oversized", "partial", "missing",
                  "failed", "no_consensus", "pct_complete", "samples_all_complete"]


def read_fasta(path):
    records, name, desc, seq = [], None, "", []
    with open(path) as handle:
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith(">"):
                if name is not None:
                    records.append((name, desc, "".join(seq)))
                parts = line[1:].split(None, 1)
                name, desc, seq = parts[0], parts[1] if len(parts) > 1 else "", []
            elif line:
                seq.append(line.strip())
    if name is not None:
        records.append((name, desc, "".join(seq)))
    return records


def kmers(seq):
    """Set of k-mers of a circular sequence, from both strands."""
    seq = seq.upper()
    if len(seq) < K:
        return set()
    out = set()
    for s in (seq, seq.translate(COMPLEMENT)[::-1]):
        doubled = s + s[:K - 1]
        out.update(doubled[i:i + K] for i in range(len(s)))
    return out


def classify(share, ratio):
    if share >= COMPLETE_SHARE:
        if ratio > LEN_HIGH:
            return "oversized"
        if ratio < LEN_LOW:
            return "partial"
        return "complete"
    return "partial" if share >= MISSING_SHARE else "missing"


def parse_joblog(path):
    """Return {job_name: (exit, runtime)} from a GNU parallel joblog."""
    jobs = {}
    if not os.path.exists(path):
        return jobs
    with open(path) as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            m = re.search(r"--out_prefix\s+(\S+)", row.get("Command", "") or "")
            if m:
                runtime = row.get("JobRuntime", "").strip()
                try:
                    runtime = f"{float(runtime):.0f}"
                except ValueError:
                    pass
                jobs[os.path.basename(m.group(1))] = (row.get("Exitval", "NA").strip(), runtime)
    return jobs


def split_name(job):
    m = re.match(r"(.+)_(\d+)$", job)
    return (m.group(1), m.group(2)) if m else (job, "NA")


def run_sample(args):
    jobs = parse_joblog(os.path.join(args.assemblies, "joblog.tsv"))
    names = set(jobs)
    if os.path.isdir(args.assemblies):
        names.update(f[:-6] for f in os.listdir(args.assemblies) if f.endswith(".fasta"))

    consensus = []
    if args.consensus and os.path.exists(args.consensus) and os.path.getsize(args.consensus) > 0:
        consensus = [(name, len(seq), kmers(seq)) for name, _, seq in read_fasta(args.consensus)]

    rows = []
    for job in sorted(names, key=lambda j: split_name(j)):
        assembler, subset = split_name(job)
        exit_code, runtime = jobs.get(job, ("NA", "NA"))
        fasta = os.path.join(args.assemblies, job + ".fasta")
        row = OrderedDict(sample_id=args.sample, assembler=assembler, subset=subset,
                          job_exit=exit_code, runtime_s=runtime, result="", plasmids_complete="",
                          n_contigs=0, n_marked_circular=0, contig_lengths="",
                          expected_size=args.expected_size, detail="")

        if not os.path.exists(fasta) or os.path.getsize(fasta) == 0:
            row["result"] = "failed"
            row["plasmids_complete"] = f"0/{len(consensus)}" if consensus else "NA"
            rows.append(row)
            continue

        contigs = read_fasta(fasta)
        row["n_contigs"] = len(contigs)
        row["n_marked_circular"] = sum(bool(re.search(r"circular=(true|yes|Y)\b", d, re.I)) for _, d, _ in contigs)
        row["contig_lengths"] = ";".join(str(len(s)) for _, _, s in contigs)

        if not consensus:
            row["result"] = "no_consensus"
            row["plasmids_complete"] = "NA"
            rows.append(row)
            continue

        # Assign each assembled contig to the consensus contig it most resembles
        # (share of the assembled contig's own k-mers). Without this, a plasmid
        # that shares sequence with another (e.g. a common backbone) could be
        # "found" inside the other plasmid's contig.
        assigned = defaultdict(list)
        for _, _, s in contigs:
            ks = kmers(s)
            if not ks:
                continue
            own = [len(ks & c_kmers) / len(ks) for _, _, c_kmers in consensus]
            best_idx = max(range(len(consensus)), key=lambda i: own[i])
            if own[best_idx] >= MISSING_SHARE:
                assigned[best_idx].append((len(s), ks))

        results, details = [], []
        for idx, (c_name, c_len, c_kmers) in enumerate(consensus):
            best = (0.0, 0)
            for length, ks in assigned[idx]:
                share = len(c_kmers & ks) / len(c_kmers) if c_kmers else 0.0
                if share > best[0]:
                    best = (share, length)
            share, length = best
            ratio = length / c_len if c_len else 0.0
            result = classify(share, ratio) if assigned[idx] else "missing"
            results.append(result)
            details.append(f"{c_name}:{result}(kmers={share:.2f},len={ratio:.2f}x)" if assigned[idx]
                           else f"{c_name}:missing")

        row["result"] = max(results, key=RANK.get)
        row["plasmids_complete"] = f"{results.count('complete')}/{len(consensus)}"
        row["detail"] = ";".join(details)
        rows.append(row)

    with open(args.out, "w", newline="") as out:
        writer = csv.DictWriter(out, fieldnames=DETAIL_FIELDS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    print(f"{args.sample}: {len(rows)} assemblies summarised", file=sys.stderr)


def run_aggregate(args):
    rows = []
    for path in args.inputs:
        with open(path) as handle:
            rows.extend(csv.DictReader(handle))
    rows.sort(key=lambda r: (r["sample_id"], r["assembler"], r["subset"]))

    with open(args.detail, "w", newline="") as out:
        writer = csv.DictWriter(out, fieldnames=DETAIL_FIELDS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)

    counts = defaultdict(lambda: defaultdict(int))
    per_sample = defaultdict(lambda: defaultdict(list))
    for r in rows:
        counts[r["assembler"]][r["result"]] += 1
        per_sample[r["assembler"]][r["sample_id"]].append(r["result"])

    with open(args.summary, "w", newline="") as out:
        writer = csv.DictWriter(out, fieldnames=SUMMARY_FIELDS, lineterminator="\n")
        writer.writeheader()
        for assembler in sorted(counts):
            c = counts[assembler]
            total = sum(c.values())
            judged = total - c["no_consensus"]
            samples = per_sample[assembler]
            all_ok = sum(all(x == "complete" for x in res) for res in samples.values())
            writer.writerow(dict(
                assembler=assembler, assemblies=total,
                complete=c["complete"], oversized=c["oversized"], partial=c["partial"],
                missing=c["missing"], failed=c["failed"], no_consensus=c["no_consensus"],
                pct_complete=f"{100 * c['complete'] / judged:.1f}" if judged else "NA",
                samples_all_complete=f"{all_ok}/{len(samples)}"))


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="mode", required=True)
    s = sub.add_parser("sample")
    s.add_argument("--sample", required=True)
    s.add_argument("--assemblies", required=True)
    s.add_argument("--expected_size", required=True)
    s.add_argument("--consensus")
    s.add_argument("--out", required=True)
    a = sub.add_parser("aggregate")
    a.add_argument("--detail", required=True)
    a.add_argument("--summary", required=True)
    a.add_argument("inputs", nargs="+")
    args = parser.parse_args()
    run_sample(args) if args.mode == "sample" else run_aggregate(args)


if __name__ == "__main__":
    main()
