// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process BAM_TO_FASTQ {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }

    input:
      tuple val(sample_ids), path(bams)

    output:
      path("*.fastq.gz")

    script:
    // PacBio delivers reads as unaligned BAM (e.g. hifi_reads.bam); convert to FASTQ.
    def ids = [sample_ids].flatten()
    def bams_list = bams instanceof Collection ? (bams as List) : [bams]
    """
    set -o pipefail
    ${[ids, bams_list].transpose().collect { id, bam -> "samtools fastq -@ ${task.cpus} '${bam}' | gzip > '${id}.fastq.gz'" }.join('\n')}
    """

    stub:
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "echo '@r1' | gzip > '${id}.fastq.gz'" }.join('\n')}
    """
}
