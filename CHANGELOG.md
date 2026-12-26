# Changelog

All notable changes to this pipeline. Versions follow [semantic versioning](https://semver.org): MAJOR for changes that break existing runs (new inputs, renamed outputs), MINOR for new features that keep old runs working, PATCH for fixes.

Add notes under **[Unreleased]** as you work; `./release.sh X.Y.Z` turns them into the release entry.

## [Unreleased]

Forked from nextflow-plasmid-autocycler v2.0.0 as nextflow-plasmid-autocycler-sample-batch.

### Added
- `--qc` (default `true`): the QC steps on the final assemblies (minimap2, pysamstats, depth plots, pLannotate, plasmid maps) are grouped in a `QC` sub-workflow; `--qc false` skips them.
- `--samplesheet` (optional CSV: `sample_id`, optional `length`): only the listed samples run, so barcodes with a few stray reads are not processed. A blank length uses the read N50; a listed sample with no read file is reported as `failed: no reads file`.
- `unclassified` reads (sample names starting with `unclassified`, any case) are always skipped.
- `--batch_size` (default 24): the per-sample steps run several samples one after another in each job, so a 385-sample run needs 17 jobs per step instead of 385. `--batch_size 1` gives one job per sample, as in nextflow-plasmid-autocycler. Outputs and the assembly report are unchanged; a failed sample does not stop its batch.

### Fixed
- `--dev false` and `--qc false` given on the command line are read as off on every Nextflow version (Nextflow 26 can pass them as the text "false", which counted as on).

## [2.0.0] - 2026-12-23

Complete rewrite of the pipeline. Runs that worked with v1 need new options (see README).

### Added
- Oxford Nanopore and PacBio HiFi input (`--platform ont | pacbio_hifi`); unaligned PacBio BAMs are converted to FASTQ.
- Genome size per sample from read N50 (NanoStat), or from an optional `--lengths` CSV.
- Medaka polishing of the Autocycler consensus (Nanopore only).
- Consistent start position and orientation for circular contigs (`fix_start.py`).
- Read mapping (minimap2), per-base statistics (pysamstats) and depth plots for each final assembly.
- Plasmid annotation (pLannotate) and circular plasmid maps.
- Per-assembler summary and a run-level assembly report (`<run>_assembly_report.csv`) with one row per contig and one row per failed sample.
- `awsbatch` profile for AWS Batch (`seqwell-batch`), with S3 default input/output paths built from `--run` and `--analysis`.
- `--dev` mode to run only the first few samples.
- `--assembler_timeout` (default 1 h; 10 min in the `test` profile): an assembler run that takes longer is stopped and Autocycler continues without it. The limit was a fixed 8 h, so one stuck Flye run could hold a sample for 8 hours.
- `tests/check_containers.sh` to check every container has the tools its step needs.
- `TROUBLESHOOTING.md`, GPL-3.0 `LICENSE`, and this changelog with `release.sh`.

### Changed
- Container images moved to versioned SeqWell images: `seqwell/autocycler:0.5.3` (adds `ps` and the Plassembler database), `seqwell/python:v2.2`, `seqwell/minimap2:v1.0`, `seqwell/plasmidmap:v1.0`.
- Input is a folder, glob or S3 prefix of per-sample FASTQ/BAM files; the sample name comes from the file name. The v1 metadata CSV (`--meta`) is replaced by the optional `--lengths` CSV.
- `--output` is now `--outdir`.

### Fixed
- Plassembler never ran in the Autocycler image because its database folder was empty.
- `--threads` given on the command line made Autocycler request the wrong number of CPUs (e.g. `--threads 1` requested 11).
- The `test` profile now uses `test_data/fastq_ont` and fits small machines such as GitHub Actions runners.
- GitHub Actions CI now runs on pinned Nextflow versions (25.10.2 and 26.10.9).

## [1.0.1] - 2026-12-23

### Fixed
- Runs with Nextflow 26: the Autocycler step failed to start with *No such variable: pair_id* (an input variable used in the `publishDir` pattern).

## [1.0.0] - 2026-01-13

First version: a Nextflow DSL2 wrapper that runs Autocycler on each sample, with the expected plasmid length from a metadata CSV, a test profile and GitHub Actions CI.
