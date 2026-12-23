// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process BAM_TO_FASTQ {
    tag "${sample_id}"

    input:
      tuple val(sample_id), path(bam)

    output:
      tuple val(sample_id), path("${sample_id}.fastq.gz")

    script:
    // PacBio delivers reads as unaligned BAM (e.g. hifi_reads.bam); convert to FASTQ.
    """
    set -o pipefail
    samtools fastq -@ ${task.cpus} ${bam} | gzip > ${sample_id}.fastq.gz
    """

    stub:
    """
    echo "@r1" | gzip > ${sample_id}.fastq.gz
    """
}
