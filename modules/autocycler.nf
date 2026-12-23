// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process AUTOCYCLER {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    // A failed sample does not stop the run; it is listed as failed in the assembly report.
    // (errorStrategy and memory are set in nextflow.config)
    publishDir "${params.outdir}/autocycler", mode: 'copy'

    input:
      tuple val(sample_ids), path(fqs), val(genome_sizes)

    output:
      path("*_autocycler.fasta"), emit: fasta, optional: true
      path("*_assemblers.csv"), emit: summary, optional: true
      path(sample_ids), emit: workdir, optional: true    // one folder per sample

    script:
    def read_type = params.read_type ?: (params.platform == 'pacbio_hifi' ? 'pacbio_hifi' : 'ont_r10')
    def ids = [sample_ids].flatten()
    def fqs_list = fqs instanceof Collection ? (fqs as List) : [fqs]
    def sizes = [genome_sizes].flatten()
    def calls = [ids, fqs_list, sizes].transpose().collect { id, fq, size -> "autocycler_one '${id}' '${fq}' ${size}" }.join('\n')
    """
    # Run Autocycler for one sample in its own folder (<sample_id>/), without
    # stopping the batch if it fails, so the per-assembler summary is still
    # written (it is most useful when Autocycler fails).
    set +e
    autocycler_one() {
        local sid=\$1 fq=\$2 size=\$3
        mkdir -p "\$sid"
        # A stuck assembler is stopped after --assembler_timeout; Autocycler goes on without it.
        ( cd "\$sid" && AUTOCYCLER_MAX_TIME=${params.assembler_timeout} \\
            autocycler_full.sh "../\$fq" "\$size" ${params.threads} ${params.jobs} "${params.assemblers}" ${read_type} )
        local status=\$?

        # Killed for memory/time (e.g. 137 = SIGKILL): fail the task so it can
        # be retried with more memory (see nextflow.config).
        case \$status in 104|134|137|139|143) exit \$status ;; esac

        local consensus="\$sid/autocycler_out/consensus_assembly.fasta"
        local consensus_opt=""
        if [[ \$status -eq 0 && -s \$consensus ]]; then
            cp "\$consensus" "\${sid}_autocycler.fasta"
            consensus_opt="--consensus \$consensus"
        else
            echo "Autocycler failed for \$sid (exit \$status); see \$sid/autocycler.stderr" >&2
        fi

        assembler_summary.py sample --sample "\$sid" --assemblies "\$sid/assemblies" \\
            --expected_size "\$size" \$consensus_opt --out "\${sid}_assemblers.csv" \\
            || echo "assembler_summary.py failed for \$sid" >&2

        rm -rf "\$sid/subsampled_reads"   # empty after the run
    }

    ${calls}
    exit 0
    """

    stub:
    def read_type = params.read_type ?: (params.platform == 'pacbio_hifi' ? 'pacbio_hifi' : 'ont_r10')
    def ids = [sample_ids].flatten()
    def sizes = [genome_sizes].flatten()
    def calls = [ids, sizes].transpose().collect { id, size -> "stub_one '${id}' ${size}" }.join('\n')
    """
    stub_one() {
        local sid=\$1 size=\$2
        mkdir -p "\$sid/assemblies"
        echo "read_type ${read_type}" > "\$sid/read_type.txt"
        printf ">1 length=2000 circular=true\\n%s\\n" \$(head -c 2000 /dev/zero | tr '\\0' 'A' | sed 's/AAAA/ACGT/g') > "\${sid}_autocycler.fasta"
        cp "\${sid}_autocycler.fasta" "\$sid/assemblies/flye_01.fasta"
        assembler_summary.py sample --sample "\$sid" --assemblies "\$sid/assemblies" \\
            --expected_size "\$size" --consensus "\${sid}_autocycler.fasta" --out "\${sid}_assemblers.csv"
    }
    ${calls}
    """
}
