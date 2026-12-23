// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PLOT_COVERAGE {
    tag "${sample_id}"
    publishDir path: "${params.outdir}/COVERAGE", pattern: '*.png', mode: 'copy' 

    input:
      tuple val(sample_id), path(depth_csv)

    output:
      tuple val(sample_id), path("${sample_id}_depth_plot.png")

    script:
      """
      plot_depth.py ${sample_id} ${depth_csv}
      """

    stub:
    """
    touch ${sample_id}_depth_plot.png
    """
}
