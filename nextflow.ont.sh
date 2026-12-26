#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
#
# ONT run on AWS Batch. With -profile awsbatch the paths come from --run and --analysis:
#   reads:   s3://seqwell-fastq/<run>_ONT/demuxed_fastq/*.fastq.gz
#   results: s3://seqwell-analysis/<run>_ONT/<analysis>
# Add --input / --outdir to use other locations.
# Set dev=true to run only the first 2 samples (results go to <analysis>_dev).
# Keep nothing (not even spaces) after the backslash at the end of a line.

input="test_data/fastq_ont/"
outdir=test_ont_out_no_qc
run=test
batch_size=2



nextflow run \
    main.nf \
    --run ${run} \
    --input "${input}" \
    --outdir "${outdir}" \
    --batch_size "${batch_size}" \
    -bg -resume
