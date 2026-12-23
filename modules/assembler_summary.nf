// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process ASSEMBLER_SUMMARY {
    publishDir "${params.outdir}/assembly_summary", mode: 'copy'

    input:
      path(sample_csvs)

    output:
      path("${params.run}_assembler_summary.csv")
      path("${params.run}_assembler_detail.csv")

    script:
    // One row per assembler for the run, plus every assembly of every sample.
    """
    assembler_summary.py aggregate \\
        --detail ${params.run}_assembler_detail.csv \\
        --summary ${params.run}_assembler_summary.csv \\
        ${sample_csvs}
    """

    stub:
    """
    assembler_summary.py aggregate \\
        --detail ${params.run}_assembler_detail.csv \\
        --summary ${params.run}_assembler_summary.csv \\
        ${sample_csvs}
    """
}
