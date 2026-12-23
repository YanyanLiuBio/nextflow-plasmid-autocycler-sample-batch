// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process AUTOCYCLER {
    tag "${sample_id}"
    // A failed sample does not stop the run; it is listed as failed in the assembly report.
    errorStrategy 'ignore'
    publishDir "${params.outdir}/autocycler", mode: 'copy'

    input:
      tuple val(sample_id), path(fq), val(genome_size)

    output:
      tuple val(sample_id), path("${sample_id}_autocycler.fasta"), emit: fasta, optional: true
      path("${sample_id}_assemblers.csv"), emit: summary
      path("${sample_id}"), emit: workdir

    script:
    def read_type = params.read_type ?: (params.platform == 'pacbio_hifi' ? 'pacbio_hifi' : 'ont_r10')
    """
    # Run Autocycler without aborting on failure, so the per-assembler summary
    # is still written (it is most useful when Autocycler fails).
    set +e
    # A stuck assembler is stopped after --assembler_timeout; Autocycler goes on without it.
    AUTOCYCLER_MAX_TIME=${params.assembler_timeout} \\
    autocycler_full.sh ${fq} ${genome_size} ${params.threads} ${params.jobs} "${params.assemblers}" ${read_type}
    status=\$?
    set -e

    # Killed for memory/time (e.g. 137 = SIGKILL): fail the task so the
    # awsbatch profile can retry it with more memory.
    case \$status in 104|134|137|139|143) exit \$status ;; esac

    consensus=autocycler_out/consensus_assembly.fasta
    if [[ \$status -eq 0 && -s \$consensus ]]; then
        cp \$consensus ${sample_id}_autocycler.fasta
        consensus_opt="--consensus \$consensus"
    else
        echo "Autocycler failed (exit \$status); see ${sample_id}/autocycler.stderr" >&2
        consensus_opt=""
    fi

    assembler_summary.py sample --sample ${sample_id} --assemblies assemblies \\
        --expected_size ${genome_size} \$consensus_opt --out ${sample_id}_assemblers.csv

    mkdir -p ${sample_id}
    for f in assemblies autocycler_out autocycler.stderr; do
        if [[ -e \$f ]]; then mv \$f ${sample_id}/; fi
    done
    """

    stub:
    def read_type = params.read_type ?: (params.platform == 'pacbio_hifi' ? 'pacbio_hifi' : 'ont_r10')
    """
    echo "read_type ${read_type}" > ${sample_id}.read_type.txt
    mkdir -p ${sample_id} assemblies
    printf ">1 length=2000 circular=true\\n%s\\n" \$(head -c 2000 /dev/zero | tr '\\0' 'A' | sed 's/AAAA/ACGT/g') > ${sample_id}_autocycler.fasta
    cp ${sample_id}_autocycler.fasta assemblies/flye_01.fasta
    assembler_summary.py sample --sample ${sample_id} --assemblies assemblies \\
        --expected_size ${genome_size} --consensus ${sample_id}_autocycler.fasta --out ${sample_id}_assemblers.csv
    """
}
