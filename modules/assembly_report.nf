// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process ASSEMBLY_REPORT {
    publishDir "${params.outdir}/assembly_summary", mode: 'copy', overwrite: true

    input:
      path(inputs_tsv)                                     // sample_id <TAB> fastq name
      path(sizes_tsv)                                      // sample_id <TAB> size <TAB> source
      path(autocycler_fastas, stageAs: 'autocycler/*')     // may be empty
      path(final_fastas, stageAs: 'final/*')               // may be empty

    output:
      path("${params.run}_assembly_report.csv")

    script:
    // One row per contig, plus one row per failed sample (see bin/assembly_report.py).
    """
    assembly_report.py \\
        --inputs ${inputs_tsv} \\
        --sizes ${sizes_tsv} \\
        --autocycler ${autocycler_fastas} \\
        --final ${final_fastas} \\
        --platform ${params.platform} \\
        --out ${params.run}_assembly_report.csv
    """

    stub:
    """
    assembly_report.py \\
        --inputs ${inputs_tsv} \\
        --sizes ${sizes_tsv} \\
        --autocycler ${autocycler_fastas} \\
        --final ${final_fastas} \\
        --platform ${params.platform} \\
        --out ${params.run}_assembly_report.csv
    """
}
