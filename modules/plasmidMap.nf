// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PLASMIDMAP {
   
    publishDir path: "${params.outdir}/plasmidmap", mode: 'copy'
    
    input:
    path(gbk_file) 

    output:
    path("*.png")

    script:
    """
    plasmidMap.r
    """

    stub:
    """
    for f in *.gbk; do touch \$(basename \$f .gbk).plasmidMap.png; done
    """
}
