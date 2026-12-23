// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PYSAMSTATS {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    publishDir path: "${params.outdir}/per_base_data_out", mode: 'copy'

    input:
      tuple val(sample_ids), path(bams), path(refs)

    output:
      path("*.per.base.csv")

    script:
    def ids = [sample_ids].flatten()
    def bams_list = bams instanceof Collection ? (bams as List) : [bams]
    def refs_list = refs instanceof Collection ? (refs as List) : [refs]
    """
    # Per-base variation table without the *_pp (properly paired) columns and the last column
    per_base_one() {
        local sid=\$1 bam=\$2 ref=\$3
        pysamstats --type variation --format csv --fasta "\$ref" "\$bam" > "\$sid.variation.csv"

        awk -F',' '
        NR==1 {
          k=0
          for(i=1; i<=NF; i++) {
            if(\$i !~ /_pp\$/) {
              keep[++k] = i
              header[k] = \$i
            }
          }
          for(i=1; i<=k; i++) {
            printf "%s%s", header[i], (i<k ? "," : "\\n")
          }
        }
        NR>1 {
          for(i=1; i<=k; i++) {
            printf "%s%s", \$keep[i], (i<k ? "," : "\\n")
          }
        }
        ' "\$sid.variation.csv" > "\$sid.temp.csv"

        awk -F',' '{ NF--; print \$0 }' OFS=',' "\$sid.temp.csv" > "\$sid.per.base.csv"
        rm -f "\$sid.temp.csv"
    }

    ${[ids, bams_list, refs_list].transpose().collect { id, bam, ref -> "per_base_one '${id}' '${bam}' '${ref}'" }.join('\n')}
    """

    stub:
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "touch '${id}.per.base.csv'" }.join('\n')}
    """
}
