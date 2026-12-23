// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process MINIMAP2 {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }

    input:
      tuple val(sample_ids), path(fqs), path(fas)

    output:
      path("*.bam"), emit: bam
      path("*.csv"), emit: metrics
      path("*.depth.csv"), emit: depth

    script:
    // map-ont for Nanopore reads, map-hifi for PacBio HiFi reads
    def preset = params.platform == 'pacbio_hifi' ? 'map-hifi' : 'map-ont'
    def ids = [sample_ids].flatten()
    def fqs_list = fqs instanceof Collection ? (fqs as List) : [fqs]
    def fas_list = fas instanceof Collection ? (fas as List) : [fas]
    """
    map_one() {
        local sid=\$1 fq=\$2 fa=\$3
        if [ -s "\$fa" ]; then
            minimap2 -t ${task.cpus} -a -x ${preset} "\$fa" "\$fq" \\
            | samtools view -bh -F 2048 - \\
            | samtools sort -o "\$sid.bam"
            samtools index "\$sid.bam"
            samtools depth -a "\$sid.bam" > "\$sid.depth.csv"
            samtools view -c "\$sid.bam" > "\$sid.count.csv"
        else
            touch "\$sid.depth.csv" "\$sid.count.csv" "\$sid.bam"
        fi
    }

    ${[ids, fqs_list, fas_list].transpose().collect { id, fq, fa -> "map_one '${id}' '${fq}' '${fa}'" }.join('\n')}
    """

    stub:
    def preset = params.platform == 'pacbio_hifi' ? 'map-hifi' : 'map-ont'
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "echo 'preset ${preset}' > '${id}.preset.txt'; touch '${id}.bam' '${id}.count.csv'; printf '1\\t1\\t10\\n' > '${id}.depth.csv'" }.join('\n')}
    """
}
