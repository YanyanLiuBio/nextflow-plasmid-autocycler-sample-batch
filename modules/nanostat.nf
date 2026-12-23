// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process NANOSTAT {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    // A sample whose NanoStat fails gets no N50 and is reported as failed (no genome size)
    publishDir "${params.outdir}/nanostat", mode: 'copy'

    input:
      tuple val(sample_ids), path(fastqs)

    output:
      path("*_nanostat.txt"), optional: true
      path("*_n50.csv"), emit: n50, optional: true

    script:
    def ids = [sample_ids].flatten()
    def fastqs_list = fastqs instanceof Collection ? (fastqs as List) : [fastqs]
    def calls = [ids, fastqs_list].transpose().collect { id, fq -> "nanostat_one '${id}' '${fq}' || echo 'NanoStat failed for ${id}' >&2" }.join('\n')
    """
    # NanoStat report + N50 for one sample; returns non-zero on failure
    nanostat_one() {
        local sid=\$1 fq=\$2
        NanoStat --fastq "\$fq" --name "\${sid}_nanostat.txt" --threads ${task.cpus} || return 1
        local n50
        n50=\$(grep -i '^Read length N50' "\${sid}_nanostat.txt" | awk '{print \$4}' | tr -d ',') || true
        printf "sample_id,n50\\n%s,%s\\n" "\$sid" "\$n50" > "\${sid}_n50.csv"
    }

    ${calls}
    """

    stub:
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "touch '${id}_nanostat.txt'; printf 'sample_id,n50\\n${id},3000.0\\n' > '${id}_n50.csv'" }.join('\n')}
    """
}
