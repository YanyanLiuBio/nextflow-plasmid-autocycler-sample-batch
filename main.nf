// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 seqWell
// Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.

nextflow.enable.dsl = 2

include { BAM_TO_FASTQ }  from './modules/bam_to_fastq.nf'
include { NANOSTAT }      from './modules/nanostat.nf'
include { AUTOCYCLER }    from './modules/autocycler.nf'
include { ASSEMBLER_SUMMARY } from './modules/assembler_summary.nf'
include { MEDAKA }        from './modules/medaka.nf'
include { FIX_START }     from './modules/fix_start.nf'
include { MINIMAP2 }      from './modules/minimap2.nf'
include { PYSAMSTATS }    from './modules/pysamstats.nf'
include { PLOT_COVERAGE } from './modules/plot_coverage.nf'
include { PLANNOTATE }    from './modules/plannotate.nf'
include { PLASMIDMAP }    from './modules/plasmidMap.nf'
include { ASSEMBLY_REPORT } from './modules/assembly_report.nf'

workflow {

    // ---- Validate parameters ----
    if (!params.input)  { error "Missing required parameter: --input (folder of FASTQ/BAM files, or a glob such as 'reads/*.fastq.gz')" }
    if (!params.outdir) { error "Missing required parameter: --outdir" }
    if (!params.run)    { error "Missing required parameter: --run (label used to name the assembly report)" }
    if (!(params.platform in ['ont', 'pacbio_hifi'])) {
        error "Invalid --platform '${params.platform}': use 'ont' (Nanopore) or 'pacbio_hifi' (PacBio HiFi)"
    }
    def is_pacbio = params.platform == 'pacbio_hifi'
    log.info "Platform: ${params.platform}" + (is_pacbio ? " (Medaka polishing skipped; minimap2 map-hifi)" : " (Medaka polishing; minimap2 map-ont)")

    // --input may be a folder or a glob; FASTQ (optionally gzipped) or unaligned BAM
    def input_ext = /\.(fastq|fq)(\.gz)?$|\.bam$/
    def pattern = params.input.toString()
    if (!(pattern.contains('*') || pattern =~ input_ext)) {
        pattern = pattern.replaceAll('/+$', '') + '/*.{fastq,fq,fastq.gz,fq.gz,bam}'
    }

    inputs_ch = Channel
        .fromPath(pattern, checkIfExists: true)
        .map { f -> tuple(f.name.replaceFirst(input_ext, ''), f) }
        .filter { sample_id, f ->
            def ok = f.size() > 0
            if (!ok) { log.warn "Skipping ${sample_id}: input file is empty" }
            ok
        }
        .toList()
        .flatMap { samples ->
            // Two files for one sample (e.g. reads.bam and reads.fastq.gz) would be mixed up downstream
            def dups = samples.groupBy { it[0] }.findAll { id, files -> files.size() > 1 }
            if (dups) {
                error "More than one input file per sample: " +
                      dups.collect { id, files -> "${id} (${files.collect { it[1].name }.join(', ')})" }.join('; ') +
                      ". Keep one file per sample in --input."
            }
            // --dev: keep only the first --dev_samples samples (by name) for a quick test
            def kept = samples.sort { it[0] }
            if (params.dev) {
                kept = kept.take(params.dev_samples as int)
                log.warn "Dev mode: running ${kept.size()} of ${samples.size()} samples (${kept.collect { it[0] }.join(', ')})"
            }
            kept
        }

    branched = inputs_ch.branch { sample_id, f ->
        bam: f.name.endsWith('.bam')
        fastq: true
    }
    BAM_TO_FASTQ( branched.bam )
    reads_ch = branched.fastq.mix(BAM_TO_FASTQ.out)

    NANOSTAT( reads_ch )

    // ---- Genome size for Autocycler: --lengths CSV if given, otherwise read N50 ----
    // N50 is -1 when NanoStat reported none, so it can be told apart from
    // samples that only appear in the --lengths CSV (those have null and are dropped).
    n50_ch = NANOSTAT.out.n50
        .map { sample_id, csv ->
            def fields = csv.readLines()[1].tokenize(',')
            def n50 = fields.size() > 1 ? fields[1].trim() : ''
            tuple(sample_id, n50.isNumber() ? (n50 as Double).intValue() : -1)
        }

    if (params.lengths) {
        lengths_ch = Channel
            .fromPath(params.lengths, checkIfExists: true)
            .splitCsv(header: true)
            .map { row ->
                def len = row.length?.trim()
                tuple(row.sample_id.trim(), len?.isNumber() ? (len as Double).intValue() : null)
            }

        size_ch = n50_ch
            .join(lengths_ch, remainder: true)
            .filter { sample_id, n50, length -> n50 != null }   // drop CSV rows with no FASTQ
            .map { sample_id, n50, length ->
                length ? tuple(sample_id, length, 'lengths_csv')
                       : tuple(sample_id, n50 > 0 ? n50 : null, 'read_n50')
            }
    } else {
        size_ch = n50_ch.map { sample_id, n50 -> tuple(sample_id, n50 > 0 ? n50 : null, 'read_n50') }
    }

    size_ok_ch = size_ch.filter { sample_id, size, source ->
        def ok = size != null && size >= 500
        if (!ok) { log.warn "Skipping ${sample_id}: no usable genome size (N50 missing or < 500 bp, and no --lengths entry)" }
        ok
    }

    // ---- Assemble, polish, standardise start ----
    AUTOCYCLER( reads_ch.join(size_ok_ch.map { sample_id, size, source -> tuple(sample_id, size) }) )

    ASSEMBLER_SUMMARY( AUTOCYCLER.out.summary.collect() )

    // Medaka is Nanopore-only. HiFi reads are accurate enough that the
    // Autocycler consensus is used directly.
    if (is_pacbio) {
        polished_ch = AUTOCYCLER.out.fasta
    } else {
        MEDAKA( reads_ch.join(AUTOCYCLER.out.fasta) )
        polished_ch = MEDAKA.out.fasta
    }

    FIX_START( polished_ch.join(AUTOCYCLER.out.fasta) )

    final_ch = FIX_START.out.fasta

    // ---- QC and annotation on the final assembly ----
    MINIMAP2( reads_ch.join(final_ch) )
    PYSAMSTATS( MINIMAP2.out.bam.join(final_ch) )
    PLOT_COVERAGE( MINIMAP2.out.depth )
    PLANNOTATE( final_ch )
    PLASMIDMAP( PLANNOTATE.out.flatten().collect() )

    // ---- Assembly report: one row per contig, plus one row per failed sample ----
    ASSEMBLY_REPORT(
        inputs_ch.map { sample_id, f -> "${sample_id}\t${f.name}" }.collectFile(name: 'inputs.tsv', newLine: true),
        size_ch.map { sample_id, size, source -> "${sample_id}\t${size}\t${source}" }.collectFile(name: 'sizes.tsv', newLine: true),
        AUTOCYCLER.out.fasta.map { sample_id, fa -> fa }.collect().ifEmpty([]),
        final_ch.map { sample_id, fa -> fa }.collect().ifEmpty([])
    )
}
