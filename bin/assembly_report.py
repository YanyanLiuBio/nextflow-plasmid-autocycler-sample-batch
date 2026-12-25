#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
"""
Write the run's assembly report: one row per contig of each final assembly,
plus one row for each sample that failed, saying at which step.

Status per sample, checked in this order:
  failed: no reads file           listed in --samplesheet but no read file in --input
  failed: no genome size          no N50/--lengths size, or size < 500 bp
  failed: autocycler              Autocycler produced no consensus
  failed: medaka or fix_start     no final assembly (ONT)
  failed: fix_start               no final assembly (PacBio HiFi; no Medaka step)
  ok                              one row per contig of <sample>.final.fasta

Inputs:
  --inputs  TSV  sample_id<TAB>fastq_name          (every input sample; NA = no read file)
  --sizes   TSV  sample_id<TAB>size<TAB>source     (size may be 'null')
  --autocycler   <sample>_autocycler.fasta files   (samples Autocycler assembled)
  --final        <sample>.final.fasta files        (samples that finished)
"""
import argparse
import csv
import os
import re

MIN_SIZE = 500
HEADER = ["sample_id", "fastq", "status", "genome_size_used", "genome_size_source",
          "n_contigs", "contig", "length", "circular"]


def read_tsv(path, ncols):
    rows = {}
    if not path or not os.path.exists(path):
        return rows
    with open(path) as fh:
        for line in fh:
            parts = line.rstrip("\n").split("\t")
            if len(parts) >= ncols and parts[0]:
                rows[parts[0]] = parts[1:ncols]
    return rows


def ids_from_files(files, suffix):
    return {os.path.basename(f)[: -len(suffix)]: f
            for f in files if os.path.basename(f).endswith(suffix)}


def fasta_contigs(path):
    """[(name, length, circular)], circular from 'circular=true' in the header."""
    contigs = []
    with open(path) as fh:
        for line in fh:
            if line.startswith(">"):
                header = line[1:].strip()
                circular = bool(re.search(r"circular=true", header, re.IGNORECASE))
                contigs.append([header.split()[0] if header else "", 0, circular])
            elif contigs:
                contigs[-1][1] += len(line.strip())
    return contigs


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--inputs", required=True)
    p.add_argument("--sizes", required=True)
    p.add_argument("--autocycler", nargs="*", default=[])
    p.add_argument("--final", nargs="*", default=[])
    p.add_argument("--platform", choices=["ont", "pacbio_hifi"], default="ont")
    p.add_argument("--out", required=True)
    args = p.parse_args()

    inputs = read_tsv(args.inputs, 2)
    sizes = read_tsv(args.sizes, 3)
    assembled = ids_from_files(args.autocycler, "_autocycler.fasta")
    finals = ids_from_files(args.final, ".final.fasta")
    late_step = "fix_start" if args.platform == "pacbio_hifi" else "medaka or fix_start"

    rows = []
    for sample_id, (fastq,) in inputs.items():
        size_txt, source = sizes.get(sample_id, ["null", "null"])
        size = int(size_txt) if size_txt.lstrip("-").isdigit() else None
        gs = str(size) if size is not None else "NA"
        src = source if source and source != "null" else "NA"

        def failed(reason):
            rows.append([sample_id, fastq, f"failed: {reason}", gs, src, "0", "NA", "NA", "NA"])

        if fastq == "NA":
            failed("no reads file")
        elif size is None or size < MIN_SIZE:
            failed("no genome size")
        elif sample_id not in assembled:
            failed("autocycler")
        elif sample_id not in finals:
            failed(late_step)
        else:
            contigs = fasta_contigs(finals[sample_id])
            for name, length, circular in contigs:
                rows.append([sample_id, fastq, "ok", gs, src, str(len(contigs)),
                             name, str(length), str(circular).lower()])

    rows.sort()
    with open(args.out, "w", newline="") as fh:
        w = csv.writer(fh, lineterminator="\n")
        w.writerow(HEADER)
        w.writerows(rows)


if __name__ == "__main__":
    main()
