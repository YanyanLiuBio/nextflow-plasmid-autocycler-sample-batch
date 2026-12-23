// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process FIX_START {
    tag "${sample_id}"
    publishDir "${params.outdir}/assembled_fasta", mode: 'copy', pattern: '*.fasta'

    input:
      // Staged in separate folders: for PacBio (no polishing) both are the same file.
      tuple val(sample_id), path(polished, stageAs: 'polished/*'), path(autocycler_fa, stageAs: 'autocycler/*')

    output:
      tuple val(sample_id), path("${sample_id}.final.fasta"), emit: fasta

    script:
    // Rotate/orient each circular contig to a reproducible start (see bin/fix_start.py).
    """
    fix_start.py ${polished} ${autocycler_fa} ${sample_id}.final.fasta
    """

    stub:
    """
    fix_start.py ${polished} ${autocycler_fa} ${sample_id}.final.fasta
    """
}
