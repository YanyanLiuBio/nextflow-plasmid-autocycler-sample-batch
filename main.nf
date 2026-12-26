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

// ---- On/off parameters ----
// Command-line values can arrive as text ("false"), which Groovy treats as true;
// read them the same way on every Nextflow version.
def flag(value) {
    return value instanceof Boolean ? value : (value as String).trim().toLowerCase() in ['true', 'yes', '1']
}

// ---- Sample selection ----
// Sample ID from a sample-sheet entry: the file name without folder or read-file ending,
// so "reads/BC_01.trimmed.fastq.gz", "reads/BC_01.trimmed" and "BC_01.trimmed" all match.
def sheetId(String s) {
    return s.trim().tokenize('/')[-1].replaceFirst(/\.(fastq|fq)(\.gz)?$|\.bam$/, '')
}

// Read a sample sheet / lengths CSV: header with sample_id and optionally length (or genome_size).
// Returns [sample_id: length or null], in file order. Blank length = use read N50.
def readSampleSheet(path, String what) {
    def lines = file(path, checkIfExists: true).readLines().findAll { line -> line.trim() && !line.startsWith('#') }
    if (!lines) { error "${what} '${path}' is empty" }
    def header = lines[0].split(',', -1).collect { col -> col.trim().toLowerCase() }
    def id_col = header.indexOf('sample_id')
    def len_col = header.indexOf('length') >= 0 ? header.indexOf('length') : header.indexOf('genome_size')
    if (id_col < 0) { error "${what} '${path}' needs a 'sample_id' column (found: ${header.join(', ')})" }
    def sheet = [:]
    lines.drop(1).eachWithIndex { line, i ->
        def cols = line.split(',', -1).collect { col -> col.trim() }
        def id = cols.size() > id_col ? sheetId(cols[id_col]) : ''
        if (!id) { return }
        def len_txt = (len_col >= 0 && cols.size() > len_col) ? cols[len_col] : ''
        if (len_txt && !len_txt.isNumber()) { error "${what} '${path}' line ${i + 2}: length '${len_txt}' is not a number (leave it blank to use the read N50)" }
        if (sheet.containsKey(id)) { error "${what} '${path}': sample '${id}' is listed more than once" }
        sheet[id] = len_txt ? (len_txt as Double).intValue() : null
    }
    if (!sheet) { error "${what} '${path}' lists no samples" }
    return sheet
}

// Up to 10 names for a log line
def shortList(List items) {
    return items.size() <= 10 ? items.join(', ') : items.take(10).join(', ') + ", ... (${items.size()} in total)"
}

// Choose the samples to run: drop empty files and, with --samplesheet, samples not on
// the sheet; then apply --dev. (unclassified reads are dropped when the files are read.)
def selectSamples(List samples, Map sheet) {
    // Two files for one sample (e.g. reads.bam and reads.fastq.gz) would be mixed up downstream
    def dups = samples.groupBy { item -> item[0] }.findAll { _id, files -> files.size() > 1 }
    if (dups) {
        error "More than one input file per sample: " +
              dups.collect { id, files -> "${id} (${files.collect { item -> item[1].name }.join(', ')})" }.join('; ') +
              ". Keep one file per sample in --input."
    }
    def kept = samples.sort { item -> item[0] }

    def empty = kept.findAll { _id, f -> f.size() == 0 }
    if (empty) { log.warn "Skipping ${empty.size()} empty input file(s): ${shortList(empty*.getAt(0))}" }
    kept = kept - empty

    if (sheet != null) {
        def not_listed = kept.findAll { id, _f -> !sheet.containsKey(id) }
        if (not_listed) { log.info "Not in --samplesheet, skipped: ${not_listed.size()} sample(s) (${shortList(not_listed*.getAt(0))})" }
        kept = kept - not_listed
        log.info "Sample sheet: running ${kept.size()} of ${sheet.size()} listed sample(s)"
    }

    if (flag(params.dev)) {
        def before = kept.size()
        kept = kept.take(params.dev_samples as int)
        log.warn "Dev mode: running ${kept.size()} of ${before} samples (${kept.collect { item -> item[0] }.join(', ')})"
    }
    if (!kept) { log.warn "No samples left to run (check --input and --samplesheet)" }
    return kept
}

// ---- Batching (--batch_size) ----
// Each per-sample process takes a batch: [[sample_ids], [file_a, ...], [file_b, ...]].
// --batch_size 1 (default): one sample per task, sent on as soon as it is ready.
// --batch_size N > 1: samples are sorted by name and grouped N per task. The sort waits
// for all samples of a step, so batches are the same on every run and -resume works.
def batched(ch) {
    def n = params.batch_size as int
    if (n <= 1) {
        return ch.map { item -> item.collect { x -> [x] } }
    }
    return ch
        .toSortedList { a, b -> a[0] <=> b[0] }
        .flatMap { items -> items.collate(n).collect { group -> group.transpose() } }
}

// Batched outputs are named <sample_id><suffix>: turn them back into [sample_id, file]
def bySample(ch, String suffix) {
    return ch.flatten().map { f -> tuple(f.name.substring(0, f.name.length() - suffix.length()), f) }
}

// ---- QC: read mapping, per-base stats, depth plots, annotation and plasmid maps ----
// Runs on the final assemblies; nothing downstream depends on it, so --qc false skips it.
workflow QC {
    take:
    reads_ch    // [sample_id, reads]
    final_ch    // [sample_id, final assembly]

    main:
    MINIMAP2( batched(reads_ch.join(final_ch)) )
    PYSAMSTATS( batched(bySample(MINIMAP2.out.bam, '.bam').join(final_ch)) )
    PLOT_COVERAGE( batched(bySample(MINIMAP2.out.depth, '.depth.csv')) )
    PLANNOTATE( batched(final_ch) )
    PLASMIDMAP( PLANNOTATE.out.flatten().collect() )
}

workflow {

    // ---- Validate parameters ----
    if (!params.input)  { error "Missing required parameter: --input (folder of FASTQ/BAM files, or a glob such as 'reads/*.fastq.gz')" }
    if (!params.outdir) { error "Missing required parameter: --outdir" }
    if (!params.run)    { error "Missing required parameter: --run (label used to name the assembly report)" }
    if (!((params.batch_size as String).isInteger() && (params.batch_size as int) >= 1)) {
        error "Invalid --batch_size '${params.batch_size}': use a whole number of 1 or more"
    }
    if (params.samplesheet && params.lengths) {
        error "Use --samplesheet or --lengths, not both (--samplesheet can hold the lengths too)"
    }
    if (!(params.platform in ['ont', 'pacbio_hifi'])) {
        error "Invalid --platform '${params.platform}': use 'ont' (Nanopore) or 'pacbio_hifi' (PacBio HiFi)"
    }
    def is_pacbio = params.platform == 'pacbio_hifi'
    log.info "Platform: ${params.platform}" + (is_pacbio ? " (Medaka polishing skipped; minimap2 map-hifi)" : " (Medaka polishing; minimap2 map-ont)")
    if ((params.batch_size as int) > 1) { log.info "Batching: up to ${params.batch_size} samples per task" }
    if (!flag(params.qc)) { log.info "QC skipped (--qc false): no mapping, per-base stats, depth plots, annotation or plasmid maps" }

    // --input may be a folder or a glob; FASTQ (optionally gzipped) or unaligned BAM
    def input_ext = /\.(fastq|fq)(\.gz)?$|\.bam$/
    def pattern = params.input.toString()
    if (!(pattern.contains('*') || pattern =~ input_ext)) {
        pattern = pattern.replaceAll('/+$', '') + '/*.{fastq,fq,fastq.gz,fq.gz,bam}'
    }

    // Optional sample sheet: only these samples run; its lengths (if filled in) set the genome size
    def sheet = params.samplesheet ? readSampleSheet(params.samplesheet, '--samplesheet') : null
    def sizes = sheet ?: (params.lengths ? readSampleSheet(params.lengths, '--lengths') : [:])
    def size_label = params.samplesheet ? 'samplesheet' : 'lengths_csv'

    files_ch = Channel
        .fromPath(pattern, checkIfExists: true)
        .map { f -> tuple(f.name.replaceFirst(input_ext, ''), f) }

    all_ch = files_ch
        .filter { sample_id, _f ->
            // Reads the demultiplexer could not assign to a barcode are never assembled
            def unclassified = sample_id.toLowerCase().startsWith('unclassified')
            if (unclassified) { log.info "Skipping ${sample_id}: unclassified reads" }
            !unclassified
        }

    inputs_ch = all_ch.toList().flatMap { samples -> selectSamples(samples, sheet) }

    // Samples on the sheet with no read file: reported as failed in the assembly report
    missing_ch = sheet == null ? Channel.empty() : files_ch
        .map { sample_id, _f -> sample_id }
        .toList()
        .flatMap { found ->
            def missing = sheet.keySet().findAll { sample_id -> !(sample_id in found) } as List
            if (missing) { log.warn "In --samplesheet but no read file in --input: ${missing.join(', ')}" }
            missing
        }

    branched = inputs_ch.branch { sample_id, f ->
        bam: f.name.endsWith('.bam')
        fastq: true
    }
    BAM_TO_FASTQ( batched(branched.bam) )
    reads_ch = branched.fastq.mix( bySample(BAM_TO_FASTQ.out, '.fastq.gz') )

    NANOSTAT( batched(reads_ch) )

    // ---- Read N50 per sample (-1 when NanoStat reported none) ----
    n50_ch = bySample(NANOSTAT.out.n50, '_n50.csv')
        .map { sample_id, csv ->
            def fields = csv.readLines()[1].tokenize(',')
            def n50 = fields.size() > 1 ? fields[1].trim() : ''
            tuple(sample_id, n50.isNumber() ? (n50 as Double).intValue() : -1)
        }

    // Genome size: from --samplesheet / --lengths when filled in, otherwise the read N50
    size_ch = n50_ch.map { sample_id, n50 ->
        sizes[sample_id] ? tuple(sample_id, sizes[sample_id], size_label)
                         : tuple(sample_id, n50 > 0 ? n50 : null, 'read_n50')
    }

    size_ok_ch = size_ch.filter { sample_id, size, source ->
        def ok = size != null && size >= 500
        if (!ok) { log.warn "Skipping ${sample_id}: no usable genome size (read N50 missing or < 500 bp, and no length in --samplesheet/--lengths)" }
        ok
    }

    // ---- Assemble, polish, standardise start ----
    AUTOCYCLER( batched(reads_ch.join(size_ok_ch.map { sample_id, size, source -> tuple(sample_id, size) })) )
    autocycler_fa_ch = bySample(AUTOCYCLER.out.fasta, '_autocycler.fasta')

    ASSEMBLER_SUMMARY( AUTOCYCLER.out.summary.collect() )

    // Medaka is Nanopore-only. HiFi reads are accurate enough that the
    // Autocycler consensus is used directly.
    if (is_pacbio) {
        polished_ch = autocycler_fa_ch
    } else {
        MEDAKA( batched(reads_ch.join(autocycler_fa_ch)) )
        polished_ch = bySample(MEDAKA.out.fasta, '_medaka.fasta')
    }

    FIX_START( batched(polished_ch.join(autocycler_fa_ch)) )
    final_ch = bySample(FIX_START.out.fasta, '.final.fasta')

    // ---- QC and annotation on the final assembly (--qc false skips them) ----
    if (flag(params.qc)) {
        QC( reads_ch, final_ch )
    }

    // ---- Assembly report: one row per contig, plus one row per failed sample ----
    ASSEMBLY_REPORT(
        inputs_ch.map { sample_id, f -> "${sample_id}\t${f.name}" }
            .mix(missing_ch.map { sample_id -> "${sample_id}\tNA" })          // on the sheet, no read file
            .collectFile(name: 'inputs.tsv', newLine: true),
        size_ch.map { sample_id, size, source -> "${sample_id}\t${size}\t${source}" }.collectFile(name: 'sizes.tsv', newLine: true),
        autocycler_fa_ch.map { sample_id, fa -> fa }.collect().ifEmpty([]),
        final_ch.map { sample_id, fa -> fa }.collect().ifEmpty([])
    )
}
