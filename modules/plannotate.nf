// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PLANNOTATE {
    tag "$sample_id"
    errorStrategy 'ignore'
    publishDir path: "${params.outdir}/GBK", pattern: '*.gbk', mode: 'copy'

    input:
    tuple val(sample_id), path(fa)

    output:
    path("*.gbk")

    script:
    // pLannotate annotates one plasmid at a time, so multi-contig assemblies are
    // split first. Single-contig samples keep the name <sample_id>.gbk; otherwise
    // each contig becomes <sample_id>_<contig>.gbk.
    """
    n_contigs=\$(grep -c '^>' ${fa})
    awk -v sid="${sample_id}" -v n="\$n_contigs" '
        /^>/ { name = substr(\$1, 2); out = (n == 1) ? sid ".fa" : sid "_" name ".fa" }
        { print > out }' ${fa}

    for f in *.fa; do
        base=\$(basename "\$f" .fa)
        mkdir -p "pl_\$base"
        plannotate batch -i "\$f" --output "pl_\$base"
        cp pl_\$base/*pLann.gbk "\$base.gbk"
    done
    """

    stub:
    """
    touch ${sample_id}.gbk
    """
}
