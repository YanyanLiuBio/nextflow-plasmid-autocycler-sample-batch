# ONT plasmid assembly: user guide

Dec 31, 2026 · @bioinfo

The pipeline turns demultiplexed Nanopore reads into one finished, polished plasmid sequence per sample, and writes a report with the size and shape of each assembly. You give it a run, an analysis name and a sample sheet; it runs on AWS Batch and writes the results to S3.

|  | Location |
| --- | --- |
| Reads (input) | `s3://seqwell-fastq/<run>_ONT/demuxed_fastq/` |
| Results (output) | `s3://seqwell-analysis/<run>_ONT/<analysis>/` |

## Step 1: Choose the run and the analysis name

- **run** is the sequencing run, for example `20260925`. The pipeline reads that run’s demultiplexed FASTQ files from `s3://seqwell-fastq/20260925_ONT/demuxed_fastq/`.
- **analysis** is the name of the results folder, for example `plasmid_assembly`. Results go to `s3://seqwell-analysis/20260925_ONT/plasmid_assembly/`.

Pick a new analysis name for each attempt you want to keep separate (for example `plasmid_assembly_customerA`). Reusing a name writes into the same folder.

## Step 2: Make the sample sheet

The sample sheet lists the samples to assemble. Only these samples run; every other barcode in the run is skipped, so barcodes with just a few stray reads don’t use any compute. Save it as a CSV file in the pipeline folder, for example `test_data/samplesheet_ont_20260925.csv`:

```csv
sample_id,length
barcode001.seqWell,6000
barcode002.seqWell,
barcode014.seqWell,
```

- **sample\_id** is the FASTQ file name without `.fastq.gz`: `barcode001.seqWell.fastq.gz` becomes `barcode001.seqWell`. The newer naming works the same way: `barcode002.s1.B01.seqWell.fastq.gz` becomes `barcode002.s1.B01.seqWell`. (`barcode001.seqWell` is the older, legacy style.)
- **length** is the expected plasmid size in bp. It is optional: leave it blank if you don’t know it, and the pipeline estimates the size from the reads. Fill it in when you know it, because the estimate is often too low for large plasmids.
- A sample on the sheet with no FASTQ file is listed as `failed: no reads file` in the report, so check the barcode names if you see that.
- `unclassified` reads are never assembled; don’t put them on the sheet.

## Step 3: Start the run

In the pipeline folder, edit the first three lines of the launch script (for example `run_assembly.sh`) and leave the rest as it is:

```bash
#!/bin/bash

run=20260925
analysis=plasmid_assembly
samplesheet=test_data/samplesheet_ont_20260925.csv

nextflow run \
    main.nf \
    --run ${run} \
    --analysis $analysis \
    --samplesheet $samplesheet \
    -profile "awsbatch" \
    -bg -resume
```

Then start it with `bash run_assembly.sh`. The run continues in the background, so you can close the terminal.

- **Progress:** `tail .nextflow.log` in the same folder shows the latest steps.
- **If it stops part-way:** fix the problem and run the same script again. `-resume` reuses the finished steps instead of starting over.
- **Don’t** leave spaces after the `\` at the end of a line: the command stops there.

## Results

Start with the assembly report: `assembly_summary/<run>_assembly_report.csv` in the results folder. It has one row per contig, plus one row for each sample that failed:

```csv
sample_id,fastq,status,genome_size_used,genome_size_source,n_contigs,contig,length,circular
barcode001.seqWell,barcode001.seqWell.fastq.gz,ok,3596,read_n50,1,1,6011,true
barcode002.seqWell,barcode002.seqWell.fastq.gz,ok,3193,read_n50,1,1,6010,true
```

A good plasmid assembly has `status` = `ok`, one contig, the expected `length` and `circular` = `true`. Any other status names the step that failed, such as `failed: autocycler` or `failed: no genome size` (too few reads to estimate the size).

| Folder | What’s in it |
| --- | --- |
| `assembly_summary/` | The assembly report |
| `assembled_fasta/` | The final plasmid sequence per sample (`<sample>.final.fasta`) |
| `GBK/` | Annotated GenBank file per sample (with QC) |
| `plasmidmap/` | Circular plasmid map picture per sample (with QC) |
| `COVERAGE/` | Read depth along each plasmid (with QC) |
| `autocycler/`, `medaka/`, `nanostat/` | Working files from each step, for troubleshooting |

## Optional steps

**QC and annotation** is off by default. When it is on, the pipeline also maps the reads back to each assembly (read depth plot), annotates the plasmid, and draws its map. The assembly report is the same either way.

To turn it on, add this line to the `nextflow run` command in the launch script, above `-profile`:

```bash
    --qc true \
```

## Tools used

1. **NanoStat**: read statistics per sample, including the N50 used as the size estimate when the sample sheet gives no length.
2. **Autocycler**: assembles each sample with several assemblers and combines them into one consensus sequence.
3. **Medaka**: polishes the consensus with the reads to correct remaining errors.
4. **fix\_start**: rotates each circular plasmid to a consistent start position.
5. QC (optional): **minimap2** and **pysamstats** for read depth and per-base checks, **pLannotate** for annotation, and a plasmid map drawing.
