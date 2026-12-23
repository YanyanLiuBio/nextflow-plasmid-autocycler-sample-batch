// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process MINIMAP2 {
  
    tag "$sample_id"

    input:
      tuple val(sample_id), path(fq), path(fa)

    output:
      tuple val(sample_id), path("${sample_id}.bam"), emit: bam
      path ("*.csv"), emit: metrics
      tuple val(sample_id), path("${sample_id}.depth.csv"), emit:depth

    script:
    // map-ont for Nanopore reads, map-hifi for PacBio HiFi reads
    def preset = params.platform == 'pacbio_hifi' ? 'map-hifi' : 'map-ont'
    """
    if [ -s "$fa" ]; then
        minimap2 -t ${task.cpus} -a -x ${preset} "$fa" "$fq" \\
        | samtools view -bh -F 2048 - \\
        | samtools sort -o ${sample_id}.bam

        samtools index ${sample_id}.bam

        samtools depth -a ${sample_id}.bam > ${sample_id}.depth.csv
        samtools view -c ${sample_id}.bam > ${sample_id}.count.csv
        
    else
        touch ${sample_id}.depth.csv
        touch ${sample_id}.count.csv
        touch ${sample_id}.bam
       
    fi
    """

    stub:
    def preset = params.platform == 'pacbio_hifi' ? 'map-hifi' : 'map-ont'
    """
    echo "preset ${preset}" > ${sample_id}.preset.txt
    touch ${sample_id}.bam ${sample_id}.count.csv
    printf "1\\t1\\t10\\n" > ${sample_id}.depth.csv
    """
}
