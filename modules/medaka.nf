// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process MEDAKA {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    // A sample whose Medaka fails gets no final assembly and is reported as failed
    publishDir "${params.outdir}/medaka", mode: 'copy', pattern: '*.fasta'

    input:
      tuple val(sample_ids), path(fqs), path(drafts)

    output:
      path("*_medaka.fasta"), emit: fasta, optional: true

    script:
    // Polish the Autocycler consensus with all reads for the sample.
    // Medaka picks the basecaller model from the read headers when available;
    // set --medaka_model to override.
    def model = params.medaka_model ? "-m ${params.medaka_model}" : ''
    def ids = [sample_ids].flatten()
    def fqs_list = fqs instanceof Collection ? (fqs as List) : [fqs]
    def drafts_list = drafts instanceof Collection ? (drafts as List) : [drafts]
    def calls = [ids, fqs_list, drafts_list].transpose().collect { id, fq, draft -> "medaka_one '${id}' '${fq}' '${draft}' || echo 'Medaka failed for ${id}' >&2" }.join('\n')
    """
    medaka_one() {
        local sid=\$1 fq=\$2 draft=\$3
        medaka_consensus -i "\$fq" -d "\$draft" -o "medaka_\$sid" -t ${task.cpus} ${model} || return 1
        cp "medaka_\$sid/consensus.fasta" "\${sid}_medaka.fasta" || return 1
        rm -rf "medaka_\$sid"
    }

    ${calls}
    """

    stub:
    def ids = [sample_ids].flatten()
    def drafts_list = drafts instanceof Collection ? (drafts as List) : [drafts]
    """
    ${[ids, drafts_list].transpose().collect { id, draft -> "sed 's/^>\\([^ ]*\\).*/>\\1/' '${draft}' > '${id}_medaka.fasta'" }.join('\n')}
    """
}
