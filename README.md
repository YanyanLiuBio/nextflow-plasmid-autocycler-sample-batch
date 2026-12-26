# Long-read Plasmid Assembly Pipeline (Autocycler)

[![Nextflow](https://img.shields.io/badge/Nextflow%20DSL2-%E2%89%A523.04.0-blue.svg)](https://www.nextflow.io/)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](LICENSE)

A Nextflow DSL2 pipeline that assembles complete plasmids from **Oxford Nanopore** or **PacBio HiFi** reads. Each sample is assembled with [Autocycler](https://github.com/rrwick/Autocycler), polished with [Medaka](https://github.com/nanoporetech/medaka) (Nanopore only), given a reproducible start position, then annotated and checked for read support. Choose the platform with `--platform` (see [Platforms](#platforms)).

<img src="assets/plasmid_assembly_pipeline.png" alt="Pipeline overview" width="450"/>

## Pipeline steps

| Step | What it does |
|---|---|
| **BAM_TO_FASTQ** | Converts unaligned BAM input (PacBio's usual delivery format) to FASTQ. Only runs for `.bam` inputs. |
| **NANOSTAT** | Read statistics per sample. The read N50 is used as the expected plasmid size unless you supply one (see `--lengths`). |
| **AUTOCYCLER** | Splits the reads into 4 subsets, assembles each with several assemblers (myloasm, miniasm, Flye, metaMDBG, Plassembler by default) and builds a consensus. Handles samples containing more than one plasmid. |
| **Assembler summary** | For every individual assembly (each assembler × read subset), records whether it recovered each plasmid in the consensus. Shows which assemblers work on your data. |
| **MEDAKA** | Nanopore only. Polishes the consensus with the sample's reads, mainly fixing homopolymer-length errors (runs like `AAAAAA`), the most common Nanopore error. Skipped for PacBio HiFi. |
| **FIX_START** | Rotates and orients every circular contig to a reproducible start position, so the same plasmid gets the same coordinates in every sample (details below). |
| **PLANNOTATE** | Annotates each plasmid with pLannotate (GenBank output). Multi-plasmid samples are split and annotated one plasmid at a time. |
| **PLASMIDMAP** | Draws a circular map from each GenBank file. |
| **MINIMAP2** | Aligns the reads back to the final assembly; produces per-position depth. |
| **PYSAMSTATS** | Per-base read counts and base composition, for spotting positions where reads disagree with the assembly. |
| **PLOT_COVERAGE** | Depth plot per sample, one panel per contig. |
| **Assembly report** | One CSV row per contig for every sample, including samples that failed and the step where they stopped. |

## Requirements

- [Nextflow](https://www.nextflow.io/) ≥ 23.04
- [Docker](https://www.docker.com/)

All tools run in containers; nothing else needs installing.

## Quick start

The run settings live in `nextflow.config`. The defaults are for a Nanopore (ONT) run: set `run` to the run name, put the reads in a folder with that name, and start the pipeline:

```groovy
// nextflow.config
params {
    run      = 'neb_20260319'   // reads in ./neb_20260319, results in ./output_neb_20260319
    platform = 'ont'
    ...
}
```

```bash
nextflow run main.nf -bg -resume      # or ./nextflow.sh
```

Anything in the config can be overridden on the command line, for example a different run, or reads stored elsewhere:

```bash
nextflow run main.nf --run neb_20260401 -resume
nextflow run main.nf --run neb_20260401 --input /path/to/fastq_folder --outdir results -resume
```

PacBio HiFi run:

```bash
nextflow run main.nf \
    --platform pacbio_hifi \
    --run my_hifi_run \
    --input /path/to/hifi_reads_folder \
    -resume
```

AWS Batch run. For an ONT run the S3 paths come from `--run` and `--analysis` (default `plasmid_assembly`):

```bash
nextflow run main.nf -profile awsbatch \
    --run 20260903 \
    --analysis plasmid_assembly \
    -bg -resume
# reads:   s3://seqwell-fastq/20260903_ONT/demuxed_fastq/*.fastq.gz
# results: s3://seqwell-analysis/20260903_ONT/plasmid_assembly
```

`--input` and `--outdir` override these paths. A PacBio HiFi run on AWS Batch needs `--input`; its results go to `s3://seqwell-analysis/<run>_PacBio/<analysis>`.

Dev mode runs only the first 2 samples (by name), to test a new run or a pipeline change cheaply. Results go to a separate folder ending in `_dev` (for example `s3://seqwell-analysis/20260903_ONT/plasmid_assembly_dev`):

```bash
nextflow run main.nf -profile awsbatch --run 20260903 --dev -bg -resume
nextflow run main.nf -profile awsbatch --run 20260903 --dev --dev_samples 4 -bg -resume   # first 4 samples
```

### Skipping QC

The steps after the final assembly (MINIMAP2, PYSAMSTATS, PLOT_COVERAGE, PLANNOTATE and PLASMIDMAP) form the `QC` sub-workflow in `main.nf`. Nothing else depends on them, so `--qc false` skips them all and the run stops after the final assemblies and the assembly report:

```bash
nextflow run main.nf -profile awsbatch --run 20260903 --qc false -bg -resume
```

The assembly report is the same with and without QC. With `--qc false` the output has no `COVERAGE/`, `per_base_data_out/`, `GBK/` or `plasmidmap/` folders.

### Batching samples

The per-sample steps run several samples one after another in each job: 24 by default (`--batch_size`). For plasmids each tool finishes in seconds, so with one job per sample most of each AWS Batch job is overhead (queueing, container start, S3 copies). In a test run, NANOSTAT ran for 1 s in a 101 s job and Autocycler for 39 s in a 150 s job. With batches of 24, a 385-sample run needs 17 jobs per step instead of 385.

```bash
nextflow run main.nf -profile awsbatch --run 20260903 -bg -resume                    # 24 per job
nextflow run main.nf -profile awsbatch --run 20260903 --batch_size 1 -bg -resume     # one job per sample
```

- The batched steps are BAM_TO_FASTQ, NANOSTAT, AUTOCYCLER, MEDAKA, FIX_START, MINIMAP2, PYSAMSTATS, PLOT_COVERAGE and PLANNOTATE. Job size (CPUs, memory) is the same as for one sample, so a batch of 24 Autocycler runs takes about 24 times as long as one.
- Outputs, file names and the assembly report are the same as with `--batch_size 1`.
- A failed sample does not stop its batch: NanoStat, Autocycler, Medaka and pLannotate failures are logged in the job's `.command.err` ("… failed for <sample>") and the sample is reported as failed.
- With `--batch_size` above 1, samples are sorted by name and each step waits until all samples of the previous step are done, so batches are the same on every run and `-resume` reuses them. Changing `--batch_size` starts those steps again.
- If an Autocycler batch is killed for running out of memory, the whole batch is retried once with twice the memory.

Test data set (Nanopore):

```bash
nextflow run main.nf -profile test -resume
```

## Inputs

**`--input`** (default: a folder named after `--run`): a folder of read files, one file per sample, or a quoted glob such as `"reads/*.fastq.gz"`. Files ending `.fastq`, `.fq`, `.fastq.gz`, `.fq.gz` or `.bam` (unaligned BAM, as PacBio delivers HiFi reads) are accepted, and a folder may mix them. The sample ID is the file name without that ending (`BC_01.trimmed.fastq.gz` becomes `BC_01.trimmed`, `m84001.hifi_reads.bc2001.bam` becomes `m84001.hifi_reads.bc2001`). Each sample must have exactly one file: if a folder holds both `x.bam` and `x.fastq.gz`, the pipeline stops and says so. Local paths and `s3://` URIs both work.

Files whose sample name starts with `unclassified` (any case), the reads the demultiplexer could not assign to a barcode, are always skipped.

**`--samplesheet`** (optional): a CSV listing the samples to assemble, with an optional expected plasmid size in bp:

```csv
sample_id,length
barcode001.seqWell,6000
barcode002.seqWell,
barcode014.seqWell,
```

- Only the listed samples run. Other files in `--input` (for example barcodes with only a few stray reads) are skipped, which saves running every step on them. The log says how many were skipped.
- `sample_id` is the read file's name without `.fastq.gz`/`.bam`; a path or a file name also works (`reads/barcode001.seqWell.fastq.gz` matches `barcode001.seqWell`).
- `length` is optional, and so is the column: leave it blank to use the read N50 for that sample. `genome_size` is accepted as the column name too.
- A listed sample with no read file is reported as `failed: no reads file` in the assembly report.
- Example: `test_data/samplesheet_ont.csv`.

Supplying sizes is recommended when you know them, because the N50 underestimates plasmid size whenever many reads are shorter than the full plasmid. In the included test data, for example, N50 was about 3.6 kb for a 6 kb plasmid. Autocycler uses the size to decide how many reads go into each subset, so a large underestimate means fewer reads per assembly. At typical plasmid depths this rarely matters, but it can for low-depth samples.

**`--lengths`** (optional, older): the same CSV format, but it only sets sizes: every sample in `--input` still runs. Use `--samplesheet` instead; the two cannot be combined.

## Parameters

| Parameter | Default | Description |
|---|---|---|
| `--run` | set in config | Run name; names the assembly report and sets the default `--input` and `--outdir` |
| `--batch_size` | `24` | Samples per job for the per-sample steps; `1` = one job per sample (see *Batching samples*) |
| `--qc` | `true` | Run the QC steps on the final assemblies (minimap2 mapping, per-base stats, depth plots, pLannotate, plasmid maps); `false` = assemble only |
| `--dev` | `false` | Run only the first `--dev_samples` samples (by name); results go to `<outdir>_dev` |
| `--dev_samples` | `2` | Number of samples in dev mode |
| `--analysis` | `plasmid_assembly` | Analysis folder under the run in `s3://seqwell-analysis` (`awsbatch` only) |
| `--input` | `<run>`; `awsbatch`: `s3://seqwell-fastq/<run>_ONT/demuxed_fastq/*.fastq.gz` | Folder of FASTQ or unaligned BAM files, a glob, or an `s3://` prefix |
| `--platform` | `ont` | `ont` (Nanopore) or `pacbio_hifi` (PacBio HiFi); see [Platforms](#platforms) |
| `--outdir` | `output_<run>`; `awsbatch`: `s3://seqwell-analysis/<run>_ONT/<analysis>` | Output folder (local path or `s3://` URI) |
| `--samplesheet` | none | CSV of samples to run (`sample_id`, optional `length`); others are skipped |
| `--lengths` | none | Older: CSV of sizes only (`sample_id,length`), all samples run |
| `--threads` | 2 | Threads per assembler job |
| `--jobs` | 2 | Assembler jobs run in parallel. Autocycler requests `threads × jobs` CPUs |
| `--assemblers` | `myloasm miniasm flye metamdbg plassembler` | Assemblers Autocycler runs, space-separated, in quotes |
| `--assembler_timeout` | `1h` | Stop any single assembler run after this time (`10m`, `1h`, ...); Autocycler continues with the other assemblies. Was a fixed 8 h |
| `--read_type` | from `--platform` | Autocycler read type. Set automatically (`ont_r10` or `pacbio_hifi`); override only for older data, e.g. `ont_r9` |
| `--medaka_model` | auto | Medaka model (Nanopore only). By default Medaka picks one from the basecaller information in the read headers |

## Platforms

`--platform` switches everything that differs between Nanopore and PacBio HiFi data in one setting:

| | `ont` (default) | `pacbio_hifi` |
|---|---|---|
| Medaka polishing | runs | skipped |
| minimap2 preset (coverage, per-base data) | `map-ont` | `map-hifi` |
| Autocycler read type | `ont_r10` | `pacbio_hifi` |

The assembler list is the same for both. All the default assemblers accept HiFi reads through Autocycler; whether each performs well on HiFi plasmid data is what the [assembler summary](#assembler-summary) shows, so check it after the first HiFi runs and adjust `--assemblers` if needed.

**Why Medaka is skipped for HiFi.** Medaka is Nanopore-specific. HiFi reads are accurate enough (typically above 99.9%) that the Autocycler consensus is used directly.

**PacBio input.** Use HiFi reads (`hifi_reads.bam`, demultiplexed with `lima`), not the full `reads.bam`, which also contains lower-accuracy reads. BAM files are converted to FASTQ automatically.

**PacBio CLR** (older, lower-accuracy PacBio data) is not supported: several assemblers perform poorly on it, and it would need PacBio's own polishing tools in place of Medaka.

## Profiles

- **default**: local execution with Docker, Nanopore settings (add `--platform pacbio_hifi` for HiFi data).
- **`test`**: runs the small data set in `test_data/fastq_test_small` (3 samples) into `test_output/`.
- **`awsbatch`**: AWS Batch (`seqwell-batch-spot-queue`) with an S3 work directory (`workDir` in the profile). A task is resubmitted up to 3 times if its spot instance is reclaimed, and Autocycler is retried once with more memory if it runs out. Run it from the EC2 orchestrator, with `--input` and `--outdir` on S3.

**AWS credentials** are not stored in `nextflow.config`. Nextflow uses the standard AWS credential chain: environment variables (`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`), `~/.aws/credentials`, or the IAM role of the machine running the pipeline.

## Outputs

```
results/
├── assembled_fasta/       <sample>.final.fasta        final assembly (polished, start-standardised)
├── assembly_summary/      <run>_assembly_report.csv   one row per contig, plus failed samples
│                          <run>_assembler_summary.csv one row per assembler for the whole run
│                          <run>_assembler_detail.csv  one row per assembly (sample × assembler × subset)
├── autocycler/            <sample>_autocycler.fasta   unpolished Autocycler consensus
│                          <sample>/                   Autocycler working files, logs and all input assemblies
│                          <sample>_assemblers.csv     per-assembler results for this sample
├── medaka/                <sample>_medaka.fasta       polished, before start standardisation (Nanopore only)
├── GBK/                   <sample>.gbk                pLannotate annotation
│                          <sample>_<contig>.gbk       (one per plasmid for multi-plasmid samples)
├── plasmidmap/            *.plasmidMap.png            circular plasmid maps
├── COVERAGE/              <sample>_depth_plot.png     read depth, one panel per contig
├── per_base_data_out/     <sample>.per.base.csv       per-base read counts (pysamstats)
├── nanostat/              <sample>_nanostat.txt, <sample>_n50.csv
└── pipeline_info/         timeline, report, trace and DAG for the run
```

Use the files in **`assembled_fasta/`** as the final result.

### Assembly report

| Column | Meaning |
|---|---|
| `sample_id`, `fastq` | Sample and its input file (FASTQ or BAM) |
| `status` | `ok`, or the step that failed: `failed: no reads file` (on the sample sheet, no read file), `failed: no genome size`, `failed: autocycler`, `failed: medaka or fix_start` (`failed: fix_start` for PacBio) |
| `genome_size_used`, `genome_size_source` | Size given to Autocycler and where it came from (`samplesheet`, `lengths_csv` or `read_n50`) |
| `n_contigs` | Number of contigs in the final assembly |
| `contig`, `length`, `circular` | One row per contig |

A failed sample does not stop the run; it appears in the report and the reason is in `.nextflow.log` and the task's work folder. Check the report after every run: a sample with `n_contigs` above 1 contains more than one plasmid (or a contaminant), and `circular=false` means Autocycler could not close the plasmid.

### Assembler summary

Autocycler builds its consensus from many individual assemblies: each assembler runs on each of 4 read subsets. The assembler summary shows how each of those assemblies compares with the consensus, which tells you which assemblers are reliable for your samples. Use it when choosing `--assemblers` for a new kind of data (for example PacBio HiFi), and when troubleshooting a sample that failed.

Each assembled contig is assigned to the consensus plasmid it most resembles, then the best match for each plasmid is classified:

| Result | Meaning |
|---|---|
| `complete` | Contains ≥ 80% of the plasmid's 15-base sequences (k-mers) and is 95–105% of its length |
| `oversized` | Contains the plasmid but is > 105% of its length: an unclipped start-end overlap, or a doubled (dimer) contig |
| `partial` | Contains 20–80% of the plasmid, or is < 95% of its length: fragmented or truncated |
| `missing` | No contig corresponds to this plasmid |
| `failed` | The assembler produced no output (see `job_exit`) |
| `no_consensus` | Autocycler failed for this sample, so only contig lengths are reported |

An assembly's overall `result` is its worst result across the sample's plasmids. The 80% k-mer threshold allows for the small error rate of a single unpolished assembly.

**`<run>_assembler_summary.csv`** has one row per assembler: how many of its assemblies fell into each category, `pct_complete` (excluding `no_consensus`), and `samples_all_complete` (samples where every one of its assemblies was complete).

**`<run>_assembler_detail.csv`** has one row per assembly with `job_exit`, `runtime_s`, `plasmids_complete` (e.g. `1/2`), contig lengths, `n_marked_circular` (contigs the assembler itself labelled circular; not all assemblers label them), and a per-plasmid `detail` column.

Two caveats:
- The comparison is with the Autocycler consensus, which is built from these same assemblies. It measures agreement with the consensus, not accuracy against the true sequence. To measure true accuracy, compare the final FASTA with a known reference.
- An assembler that is consistently `partial`, `missing` or `failed` adds noise and runtime without helping. Autocycler tolerates an occasional bad input assembly, but it relies on most of them being complete, so consider removing such assemblers from `--assemblers`.

## How the start position is standardised

Circular contigs come out of Autocycler and Medaka starting at an arbitrary position and on an arbitrary strand. Circlator's `fixstart` was used for this before, but it only standardises the start when it finds a *dnaA* gene, which plasmids usually lack. Otherwise it starts at the predicted gene nearest the middle of the contig, which still depends on the original start. In testing on two identical plasmids from different samples, it produced different start positions on opposite strands.

`bin/fix_start.py` instead looks at every 31-base sequence (k-mer) in the plasmid on both strands. It ignores any that occur more than once (repeats) or contain a run of 4+ identical bases (where Nanopore errors concentrate), and picks the one with the lowest fixed hash value. The plasmid is rotated, and reverse-complemented if needed, to start with that k-mer. The choice depends only on the sequence, so:

- identical plasmids always get identical coordinates, whatever their original start and strand;
- a SNP or small indel elsewhere in the plasmid does not move the start, so closely related plasmids line up too.

The start is consistent but not biologically meaningful: it is not the origin of replication or any particular feature. Linear contigs are left unchanged.

## Notes and known limitations

- **Plassembler database.** Plassembler needs a database, which Autocycler finds via `$PLASSEMBLER_DB`. The Dockerfile in `docker/` downloads it, but images built from older Dockerfiles do not include it. In that case every Plassembler job fails and Autocycler continues with the other assemblers, without any error. To check, look at `autocycler/<sample>/assemblies/joblog.tsv` (non-zero `Exitval` for plassembler jobs). Plassembler is also designed for bacterial genomes with a chromosome, so you may prefer to drop it: `--assemblers "myloasm miniasm flye metamdbg"`.
- **Polishing near the contig ends (Nanopore).** Medaka polishes a circular plasmid as if it were linear, and reads that cross the point where the circle was cut cannot align across it. Depth therefore drops toward both ends of each contig in the coverage plots. That region gets less polishing support, so check `per_base_data_out/` there if accuracy at every base matters.
- **Depth bumps.** A stretch with clearly higher depth than the rest of a plasmid usually means that sequence is present twice. It may be shared with another plasmid in the same sample (for example a common backbone) or be a repeat that was assembled as one copy. It is worth a look in multi-plasmid samples.
- **Validate before relying on it.** Run a few samples with known sequences and compare the final FASTAs base by base.

## Checking the containers

`tests/check_containers.sh` checks every container named in `nextflow.config`:

- the image has a `linux/amd64` build (needed on AWS Batch);
- `bash` and `ps` are present (Nextflow needs `ps` for task metrics; without it you see *Command 'ps' required by nextflow to collect task metrics cannot be found*);
- the tools, Python modules and R packages that each process uses are present (for Autocycler this includes every assembler and the Plassembler database).

Run it from the pipeline folder with Docker running:

```bash
tests/check_containers.sh                    # all processes
tests/check_containers.sh AUTOCYCLER MEDAKA  # selected processes
```

It prints any failed checks and writes `container_check.tsv` (every check) and `container_check.log` (Docker output) to the current folder. On an Apple Silicon Mac the amd64 images run under emulation, so the first run is slow while the images download.

## Building the Autocycler container

```bash
cd docker
docker build --platform linux/amd64 -t seqwell/autocycler:<new_tag> .
docker push seqwell/autocycler:<new_tag>
```

Then update the `AUTOCYCLER` container in `nextflow.config`. The config currently points at `seqwell/autocycler:0.5.4`. Images for the other steps are defined in the separate docker-images repo.

## Troubleshooting

Problems met during the first AWS Batch runs, with causes and fixes, are in [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

## License

This pipeline is free software, licensed under the [GNU General Public License v3.0](LICENSE) (GPL-3.0-only). You may use, copy, modify and share it under that license's terms; it comes with no warranty.

`bin/autocycler_full.sh` is adapted from Ryan Wick's `autocycler_full.sh` in [Autocycler](https://github.com/rrwick/Autocycler) (© 2025 Ryan Wick, GPL-3.0). This version takes the plasmid size, the assembler list and the read type as arguments; the changes are listed at the top of the file.

The pipeline runs third-party tools (Autocycler and its assemblers, Medaka, minimap2, NanoStat, pysamstats, pLannotate and others) from their own containers. Each tool keeps its own license; none of them is distributed in this repository.
