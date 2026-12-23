// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process NANOSTAT {
    tag "$sample_id"

    errorStrategy 'ignore'
    publishDir "${params.outdir}/nanostat", mode: 'copy'

    input:
    tuple val(sample_id), path(fastq)

    output:
    path("${sample_id}_nanostat.txt")
    tuple val(sample_id), path("${sample_id}_n50.csv"), emit: n50
    

    script:
    """
    # Run NanoStat (writes ${sample_id}_nanostat.txt)
    NanoStat --fastq $fastq --name ${sample_id}_nanostat.txt --threads ${task.cpus}

    # Extract N50 from the line "Read length N50:"
    n50=\$(grep -i '^Read length N50' ${sample_id}_nanostat.txt | awk '{print \$4}' | tr -d ',')

    # If missing, leave blank
    if [ -z "\$n50" ]; then n50=""; fi

    # Create CSV output
    echo "sample_id,n50" > ${sample_id}_n50.csv
    echo "${sample_id},\$n50" >> ${sample_id}_n50.csv
    """

    stub:
    """
    touch ${sample_id}_nanostat.txt
    printf "sample_id,n50\\n${sample_id},3000.0\\n" > ${sample_id}_n50.csv
    """
}
