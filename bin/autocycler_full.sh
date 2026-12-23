#!/usr/bin/env bash

# This script is a wrapper for running a fully-automated Autocycler assembly.

# Usage:
#   autocycler_full.sh <read_fastq> <genome_size> <threads> <jobs> [assemblers] [read_type]
#
#   assemblers: space-separated list, e.g. "myloasm miniasm flye metamdbg plassembler"
#
# Copyright 2025 Ryan Wick (rrwick@gmail.com)
# Licensed under the GNU General Public License v3.
# See https://www.gnu.org/licenses/gpl-3.0.html.
# Original: https://github.com/rrwick/Autocycler
#
# Modified by seqWell, October 2026 (SPDX-License-Identifier: GPL-3.0-only):
#   - genome size is supplied by the caller (expected plasmid length or read N50)
#   - the per-assembler time limit can be set with AUTOCYCLER_MAX_TIME (December 2026)
#     instead of being estimated with `autocycler helper genome_size`
#   - the assembler list and read type are arguments
#   - arguments (genome size, read type) are checked before any assembly starts

# Ensure script exits on error.
set -e

# Get arguments.
reads=$1                 # input reads FASTQ
genome_size=$2           # expected plasmid/genome size in bp
threads=$3               # threads per job
jobs=$4                  # number of simultaneous jobs
assemblers=${5:-"myloasm miniasm flye metamdbg plassembler"}
read_type=${6:-ont_r10}  # read type (default = ont_r10)

# Input assembly jobs that exceed this time limit will be killed.
# Set AUTOCYCLER_MAX_TIME to change it (GNU parallel format: 600, 10m, 1h, ...).
max_time=${AUTOCYCLER_MAX_TIME:-8h}

# Validate input parameters
if [[ -z "$reads" || -z "$genome_size" || -z "$threads" || -z "$jobs" ]]; then
    echo "Usage: $0 <read_fastq> <genome_size> <threads> <jobs> [assemblers] [read_type]" 1>&2
    exit 1
fi
if ! [[ "$genome_size" =~ ^[0-9]+$ ]] || (( genome_size < 500 )); then
    echo "Error: genome_size must be a whole number of bp >= 500 (got '$genome_size')." 1>&2
    exit 1
fi
if [[ ! -f "$reads" ]]; then
    echo "Error: Input file '$reads' does not exist." 1>&2
    exit 1
fi
if (( threads > 128 )); then threads=128; fi  # Flye won't work with more than 128 threads
case $read_type in
    ont_r9|ont_r10|pacbio_clr|pacbio_hifi) ;;
    *) echo "Error: read_type must be ont_r9, ont_r10, pacbio_clr or pacbio_hifi" 1>&2; exit 1 ;;
esac

# Step 1: subsample the long-read set into multiple files
autocycler subsample \
--reads "$reads" \
--out_dir subsampled_reads \
--genome_size "$genome_size" 2>> autocycler.stderr

# Step 2: assemble each subsampled file
mkdir -p assemblies
rm -f assemblies/jobs.txt
for assembler in $assemblers; do
    for i in 01 02 03 04; do
        echo "autocycler helper $assembler \
        --reads subsampled_reads/sample_$i.fastq \
        --out_prefix assemblies/${assembler}_$i \
        --threads $threads \
        --genome_size $genome_size \
        --read_type $read_type" \
        --min_depth_rel 0.1 >> assemblies/jobs.txt
    done
done
set +e
nice -n 19 parallel --jobs "$jobs" \
--joblog assemblies/joblog.tsv \
--results assemblies/logs \
--timeout "$max_time" \
--halt never < assemblies/jobs.txt
exit_code=$?
set -e

if [ $exit_code -ne 0 ]; then
    echo "Warning: Some assembly jobs failed. Check assemblies/joblog.tsv for details." 1>&2
fi

# Give circular contigs from Plassembler extra clustering weight
shopt -s nullglob
for f in assemblies/plassembler*.fasta; do
    sed -i 's/circular=True/circular=True Autocycler_cluster_weight=3/' "$f"
done

# Give contigs from Canu and Flye extra consensus weight
for f in assemblies/canu*.fasta assemblies/flye*.fasta; do
    sed -i 's/^>.*$/& Autocycler_consensus_weight=2/' "$f"
done
shopt -u nullglob

# Remove the subsampled reads to save space
rm subsampled_reads/*.fastq

# Step 3: compress the input assemblies into a unitig graph
autocycler compress -i assemblies -a autocycler_out 2>> autocycler.stderr

# Step 4: cluster the input contigs into putative genomic sequences
autocycler cluster -a autocycler_out 2>> autocycler.stderr

# Steps 5 and 6: trim and resolve each QC-pass cluster
shopt -s nullglob
clusters=(autocycler_out/clustering/qc_pass/cluster_*)
shopt -u nullglob
if (( ${#clusters[@]} == 0 )); then
    echo "Error: no clusters passed Autocycler QC - the input assemblies did not agree." 1>&2
    echo "Check assemblies/joblog.tsv and autocycler.stderr." 1>&2
    exit 1
fi
for c in "${clusters[@]}"; do
    autocycler trim -c "$c" 2>> autocycler.stderr
    autocycler resolve -c "$c" 2>> autocycler.stderr
done

# Step 7: combine resolved clusters into a final assembly
autocycler combine -a autocycler_out -i autocycler_out/clustering/qc_pass/cluster_*/5_final.gfa 2>> autocycler.stderr
