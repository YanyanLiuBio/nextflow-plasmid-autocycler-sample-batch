#!/bin/bash

run=20260925
analysis=plasmid_assembly_no_qc_test_run
samplesheet=test_data/samplesheet_ont_20260925.csv


nextflow run \
    main.nf \
    --run ${run} \
    --analysis $analysis \
    --samplesheet $samplesheet \
    -profile "awsbatch" \
    -bg -resume
