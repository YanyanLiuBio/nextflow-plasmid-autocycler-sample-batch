// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process FIX_START {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    publishDir "${params.outdir}/assembled_fasta", mode: 'copy', pattern: '*.fasta'

    input:
      // Staged in separate folders: for PacBio (no polishing) both are the same file.
      tuple val(sample_ids), path(polished, stageAs: 'polished/*'), path(autocycler_fa, stageAs: 'autocycler/*')

    output:
      path("*.final.fasta"), emit: fasta

    script:
    // Rotate/orient each circular contig to a reproducible start (see bin/fix_start.py).
    def ids = [sample_ids].flatten()
    def polished_list = polished instanceof Collection ? (polished as List) : [polished]
    def autocycler_fa_list = autocycler_fa instanceof Collection ? (autocycler_fa as List) : [autocycler_fa]
    """
    ${[ids, polished_list, autocycler_fa_list].transpose().collect { id, pol, auto -> "fix_start.py '${pol}' '${auto}' '${id}.final.fasta'" }.join('\n')}
    """

    stub:
    def ids = [sample_ids].flatten()
    def polished_list = polished instanceof Collection ? (polished as List) : [polished]
    def autocycler_fa_list = autocycler_fa instanceof Collection ? (autocycler_fa as List) : [autocycler_fa]
    """
    ${[ids, polished_list, autocycler_fa_list].transpose().collect { id, pol, auto -> "fix_start.py '${pol}' '${auto}' '${id}.final.fasta'" }.join('\n')}
    """
}
