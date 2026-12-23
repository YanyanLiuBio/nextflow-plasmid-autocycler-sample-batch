// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

process PLANNOTATE {
    // One task handles a batch of samples (--batch_size; 1 = one sample per task)
    tag { def ids = [sample_ids].flatten(); ids.size() > 1 ? "${ids[0]} +${ids.size() - 1}" : ids[0] }
    // A sample whose pLannotate fails gets no GenBank file; the batch carries on
    publishDir path: "${params.outdir}/GBK", pattern: '*.gbk', mode: 'copy'

    input:
      tuple val(sample_ids), path(fas)

    output:
      path("*.gbk"), optional: true

    script:
    // pLannotate annotates one plasmid at a time, so multi-contig assemblies are
    // split first. Single-contig samples keep the name <sample_id>.gbk; otherwise
    // each contig becomes <sample_id>_<contig>.gbk.
    def ids = [sample_ids].flatten()
    def fas_list = fas instanceof Collection ? (fas as List) : [fas]
    def calls = [ids, fas_list].transpose().collect { id, fa -> "annotate_one '${id}' '${fa}' || echo 'pLannotate failed for ${id}' >&2" }.join('\n')
    """
    annotate_one() {
        local sid=\$1 fa=\$2 dir="split_\$1" out="gbk_\$1"
        mkdir -p "\$dir" "\$out" || return 1
        local n_contigs
        n_contigs=\$(grep -c '^>' "\$fa") || return 1
        awk -v sid="\$sid" -v n="\$n_contigs" -v d="\$dir" '
            /^>/ { name = substr(\$1, 2); out = d "/" ((n == 1) ? sid ".fa" : sid "_" name ".fa") }
            { print > out }' "\$fa" || return 1

        local f base
        for f in "\$dir"/*.fa; do
            base=\$(basename "\$f" .fa)
            mkdir -p "pl_\$base"
            plannotate batch -i "\$f" --output "pl_\$base" || return 1
            cp pl_\$base/*pLann.gbk "\$out/\$base.gbk" || return 1
        done
        # all contigs annotated: keep this sample's GenBank files
        mv "\$out"/*.gbk .
    }

    ${calls}
    """

    stub:
    def ids = [sample_ids].flatten()
    """
    ${ids.collect { id -> "touch '${id}.gbk'" }.join('\n')}
    """
}
