// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PLOT_COVERAGE {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    publishDir path: "${params.outdir}/COVERAGE", pattern: '*.png', mode: 'copy'

    input:
      tuple val(sample_ids), path(depth_csvs)

    output:
      path("*_depth_plot.png")

    script:
    def ids = [sample_ids].flatten()
    def depth_csvs_list = depth_csvs instanceof Collection ? (depth_csvs as List) : [depth_csvs]
    """
    ${[ids, depth_csvs_list].transpose().collect { id, csv -> "plot_depth.py '${id}' '${csv}'" }.join('\n')}
    """

    stub:
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "touch '${id}_depth_plot.png'" }.join('\n')}
    """
}
