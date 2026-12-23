#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
"""
Give every circular contig a reproducible start position and strand.

Usage: fix_start.py <polished.fasta> <autocycler.fasta> <out.fasta> [k]

Why: Autocycler (and Medaka) leave circular contigs starting at an arbitrary
position, so the same plasmid gets different coordinates in different samples.
Circlator fixstart only standardises the start when it finds a dnaA gene; on
plasmids it falls back to the predicted gene nearest the contig's middle,
which still depends on the original start (and can flip the strand).

How: for each circular contig, look at every k-mer (default k=31) on both
strands, keeping only k-mers that occur exactly once (so repeats cannot make
the choice ambiguous) and skipping k-mers that contain a homopolymer of 4+
bases (Nanopore errors concentrate there). Pick the k-mer with the smallest stable hash value,
then rotate (and reverse-complement if needed) so the contig starts with it.
The choice depends only on the sequence itself, so identical plasmids always
get identical coordinates, and a small difference elsewhere in the plasmid
does not move the start.

Circularity is read from the Autocycler FASTA headers ("circular=true"),
because Medaka drops header descriptions. Linear contigs are left unchanged.
Output headers are rewritten as: >name length=N circular=true|false
"""
import hashlib
import re
import sys

HOMOPOLYMER = re.compile(r"(A{4,}|C{4,}|G{4,}|T{4,})")
COMPLEMENT = str.maketrans("ACGTNacgtn", "TGCANtgcan")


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


def revcomp(seq):
    return seq.translate(COMPLEMENT)[::-1]


def kmer_hash(kmer):
    return hashlib.blake2b(kmer.encode(), digest_size=8).digest()


def anchor_start(seq, k):
    """Return (rotated_seq, start, reversed) for a circular sequence."""
    n = len(seq)
    if n < 2 * k:
        return seq, 0, False
    strands = ((False, seq.upper()), (True, revcomp(seq.upper())))
    kmers = {}
    for strand_rev, s in strands:
        doubled = s + s[: k - 1]
        for i in range(n):
            kmers.setdefault(doubled[i:i + k], []).append((i, strand_rev))
    best = None
    for kmer, hits in kmers.items():
        # Only k-mers seen exactly once on the two strands: a k-mer inside a
        # repeat (or a palindrome) would have several possible start positions.
        if len(hits) != 1 or HOMOPOLYMER.search(kmer) or "N" in kmer:
            continue
        key = (kmer_hash(kmer), kmer)
        if best is None or key < best[0]:
            best = (key,) + hits[0]
    if best is None:  # no usable k-mer: leave unchanged
        return seq, 0, False
    _, i, strand_rev = best
    s = revcomp(seq) if strand_rev else seq
    return s[i:] + s[:i], i, strand_rev


def main():
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    polished, autocycler, out_path = sys.argv[1:4]
    k = int(sys.argv[4]) if len(sys.argv) == 5 else 31

    circular = {}
    for name, desc, _ in read_fasta(autocycler):
        circular[name] = bool(re.search(r"circular=true", desc, re.IGNORECASE))

    records = read_fasta(polished)
    if not records:
        sys.exit("ERROR: no sequences in " + polished)

    with open(out_path, "w") as out:
        for name, _, seq in records:
            is_circ = circular.get(name, False)
            if is_circ:
                seq, start, rev = anchor_start(seq, k)
                print(f"{name}: circular, new start at {'reverse-strand ' if rev else ''}"
                      f"position {start + 1}", file=sys.stderr)
            else:
                print(f"{name}: linear or unknown, left unchanged", file=sys.stderr)
            out.write(f">{name} length={len(seq)} circular={'true' if is_circ else 'false'}\n")
            for i in range(0, len(seq), 80):
                out.write(seq[i:i + 80] + "\n")


if __name__ == "__main__":
    main()
