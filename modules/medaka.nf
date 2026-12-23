// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process MEDAKA {
    tag "${sample_id}"
    errorStrategy 'ignore'
    publishDir "${params.outdir}/medaka", mode: 'copy', pattern: '*.fasta'

    input:
      tuple val(sample_id), path(fq), path(draft)

    output:
      tuple val(sample_id), path("${sample_id}_medaka.fasta"), emit: fasta

    script:
    // Polish the Autocycler consensus with all reads for the sample.
    // Medaka picks the basecaller model from the read headers when available;
    // set --medaka_model to override.
    def model = params.medaka_model ? "-m ${params.medaka_model}" : ''
    """
    medaka_consensus \\
        -i ${fq} \\
        -d ${draft} \\
        -o medaka_out \\
        -t ${task.cpus} ${model}

    cp medaka_out/consensus.fasta ${sample_id}_medaka.fasta
    """

    stub:
    """
    sed 's/^>\\([^ ]*\\).*/>\\1/' ${draft} > ${sample_id}_medaka.fasta
    """
}
