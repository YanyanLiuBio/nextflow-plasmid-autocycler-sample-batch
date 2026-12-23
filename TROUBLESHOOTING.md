# Troubleshooting notes: first AWS Batch runs (2026-12-21 to 2026-12-22)

Notes from getting `nextflow-plasmid-autocycler` running on AWS Batch (`seqwell-batch`, us-east-1) for ONT run `20260319` in dev mode. The issues are listed in the order they came up. Each entry gives the symptom, the cause and the fix.

**Final working setup:**

- Nextflow 22.04.5, launched from the EC2 orchestrator
- `aws.batch.cliPath = '/opt/nextflow/bin/aws'`
- `workDir = 's3://seqwell-dev/nf-work/'`
- AUTOCYCLER container `seqwell/autocycler:0.5.3` (rebuilt; runs as `mambauser`)

---

## 1. `Command 'ps' required by nextflow to collect task metrics cannot be found`

**Symptom:** a warning for several processes, and no CPU or memory numbers in the report and trace files.

**Cause:** these images had no `ps`. `tests/check_containers.sh` found it missing in BAM_TO_FASTQ, AUTOCYCLER, ASSEMBLER_SUMMARY, MINIMAP2, PLOT_COVERAGE and PLASMIDMAP.

**Fix:** new image versions, each built `FROM` the old image with only `procps` added, so every tool keeps its version. The Dockerfiles and READMEs are in the docker-images repo.

| Old image | New image |
|---|---|
| `seqwell/python:v2.1` | `seqwell/python:v2.2` |
| `cautree/minimap2` (latest) | `seqwell/minimap2:v1.0` |
| `cautree/plasmidmap:latest` | `seqwell/plasmidmap:v1.0` |
| `seqwell/autocycler:0.5.2` | `seqwell/autocycler:0.5.3` (also adds the Plassembler database, see 3) |

`tests/check_containers.sh` checks every container in `nextflow.config`: the linux/amd64 build, `bash`/`ps`, the tools each process uses, and `PLASSEMBLER_DB`.

## 2. Image platform on an Apple Silicon Mac

**Symptoms:**

- *"The requested image's platform (linux/amd64) does not match the detected host platform (linux/arm64/v8)"*
- `docker pull seqwell/autocycler:0.5.3` fails with *"no matching manifest for linux/arm64/v8"*

**Cause:** the images are built for linux/amd64 only, which is what AWS Batch needs. A plain `docker pull` on an arm64 Mac asks for arm64.

**Fix:** nothing is wrong with the images.

- Pull with `--platform linux/amd64`.
- `docker.runOptions` in `nextflow.config` now includes `--platform linux/amd64`, so local runs request amd64 explicitly.
- Optional: `export DOCKER_DEFAULT_PLATFORM=linux/amd64`.

## 3. Plassembler database missing from the Autocycler image

**Symptom:** the container check reported `env:PLASSEMBLER_DB MISSING`.

**Cause:** `seqwell/autocycler:0.5.2` has an **empty** `/opt/plassembler_db`. Every Plassembler job inside Autocycler failed, and Autocycler carried on without it, with no error.

**Fix:** download the database in the image build:

```dockerfile
ENV PLASSEMBLER_DB=/opt/plassembler_db
RUN plassembler download -d /opt/plassembler_db --force && ...
```

`--force` is needed because the folder already exists in 0.5.2. Without it, `plassembler download` refuses to write into the folder.

Two build mistakes along the way:

- A Dockerfile line was pasted into the terminal (`zsh: command not found: RUN`). Dockerfile steps go in the `Dockerfile`, not the shell.
- The `ENV` line and the comment above it ran together into `ENV PLASSEMBLER_DB --force is needed.`, so the variable held the comment text. The build warning `LegacyKeyValueFormat` on that line was the clue. The `ENV` line must read exactly `ENV PLASSEMBLER_DB=/opt/plassembler_db`, on its own line.

Check after building:

```bash
docker run --rm --platform linux/amd64 seqwell/autocycler:0.5.3 \
    sh -c 'echo "DB=$PLASSEMBLER_DB" && ls "$PLASSEMBLER_DB"'
# DB=/opt/plassembler_db
# plsdb_2023_11_03_v2.msh  plsdb_2023_11_03_v2.tsv
```

## 4. Wrong input: raw MinKNOW chunks instead of demuxed samples

**Symptom:** tasks named like `NANOSTAT (FBH10280_pass_88341b44_ce11ca42_1)`.

**Cause:** `--input` pointed at `s3://seqwell-ont/<run>/fastq_pass/`, which holds the raw, non-demuxed MinKNOW chunk files. The pipeline treats each FASTQ as one sample.

**Fix:** with `-profile awsbatch`, the default input is now the demuxed per-sample FASTQs:

| | Path |
|---|---|
| Input | `s3://seqwell-fastq/<run>_ONT/demuxed_fastq/*.fastq.gz` |
| Output | `s3://seqwell-analysis/<run>_ONT/<analysis>` |

`--dev` runs only the first `--dev_samples` (default 2) samples, sorted by name, and writes to `<analysis>_dev`.

Also in the launch script: whitespace after a trailing `\` ends the command at that line.

## 5. `not authorized to perform: batch:TagResource`

**Symptom:** e.g. `User: .../nextflow-svc is not authorized to perform: batch:TagResource on resource: ...job-definition/nf-seqwell-autocycler-0-5-3`. It failed for some processes but not others, and seemed not to be reproducible.

**Cause:**

- Nextflow **23.04 and later** add tags (`nextflow.io/createdAt`, `nextflow.io/version`) when they register a Batch job definition. This was added in 23.02.0-edge, commit `b465ac52a`, Feb 2023. Nextflow 22.10.x and older don't tag.
- `nextflow-svc` has no `batch:TagResource` permission.
- A job definition is registered only the first time a container image is used. So the error appears once per new image, and later runs reuse the existing definition and work. That's why NANOSTAT failed once and then worked.
- It never showed up before because production runs use Nextflow 22.x on the EC2 orchestrator.

**Workaround in use:** run with Nextflow 22.04.5.

**Lasting fix (still to do before using Nextflow ≥ 23.04):** allow tagging for `nextflow-svc` in Terraform, either inside `aws_iam_policy.nextflow_submitter` or as a separate policy:

```hcl
{
  Sid      = "BatchTagResource"
  Effect   = "Allow"
  Action   = ["batch:TagResource"]
  Resource = [
    "arn:aws:batch:*:<account-id>:job-definition/*",
    "arn:aws:batch:*:<account-id>:job/*"
  ]
}
```

Apply it with admin credentials. `nextflow-svc` can't change its own permissions.

## 6. `Invalid AWS Batch job definition -- provide a Docker image name`

**Symptom:** AUTOCYCLER only, under `-profile awsbatch`.

**Cause:** the config had **two** `withName:AUTOCYCLER` blocks: one in the main `process` block (container, cpus, memory) and one in the `awsbatch` profile (errorStrategy, maxRetries, memory). A second `withName` block for the same process **replaces** the first rather than merging with it, so under `awsbatch` AUTOCYCLER had no container. `nextflow config -profile awsbatch` shows this: the block lists `errorStrategy` but no `container`.

**Fix:** one AUTOCYCLER block in the main `process` block. Executor-specific memory goes in a closure:

```groovy
withName:AUTOCYCLER {
    container     = 'seqwell/autocycler:0.5.3'
    cpus          = { params.threads * params.jobs }
    memory        = { (task.executor == 'awsbatch' ? 8.GB : 16.GB) * task.attempt }
    errorStrategy = { task.exitStatus in [137, 143, 104, 134, 139] && task.attempt == 1 ? 'retry' : 'ignore' }
    maxRetries    = 1
}
```

Rule: no `withName` blocks inside profiles.

Check:

```bash
nextflow config -profile awsbatch | grep -A2 "withName:AUTOCYCLER"   # first line must be container
```

## 7. Autocycler image ran as the wrong user

**Cause:** the first `0.5.3` build ended with `USER 1000`, which was a guess. User 1000 doesn't exist in the image. `0.5.2` runs as `mambauser` (uid 57439).

**Fix:** rebuilt and **overwrote** `seqwell/autocycler:0.5.3` with `BASE_USER=mambauser`. Overwriting the tag was acceptable because the first 0.5.3 never produced a result.

Before writing a Dockerfile that builds on an existing image, check its user:

```bash
docker image inspect -f 'user="{{.Config.User}}"' <base image>
```

## 8. `Essential container in task exited` (no `.exitcode`) and local `Permission denied`

**Symptoms:**

- On AWS Batch, AUTOCYCLER jobs stopped within minutes with no exit code.
- Locally on EC2, `bin/autocycler_full.sh: Permission denied` (exit 126).

**Cause:** the copy of the pipeline on EC2 (`/mnt/2026_shared/...`) was out of date. The run log showed:

- `cliPath: /home/ec2-user/miniconda/bin/aws`. This path doesn't exist on the Batch hosts, so the task couldn't even download its own script.
- `workDir` set to an old placeholder (`s3://seqwell-analysis/nextflow-work/plasmid-autocycler`).
- AWS keys written in the config.

**Fix:** update the EC2 copy:

- `aws.batch.cliPath = '/opt/nextflow/bin/aws'`
- `workDir = 's3://seqwell-dev/nf-work/'`
- no keys in the config; Nextflow uses `~/.aws/credentials`

The local `Permission denied` also didn't happen after the update. If it comes back, check `ls -l bin/` (the scripts need `x`; fix with `chmod +x bin/*`), and check `mount | grep 2026_shared` for `noexec`.

The "Failed to publish file … seqwell-analysis" warnings and the `listObject` error from earlier runs also didn't come back after the config was fixed.

---

## Checklist before a Batch run

1. Use one copy of the pipeline: `git pull` on EC2. Don't copy files around by hand.
2. Check the settings that matter:
   ```bash
   grep -n "cliPath\|workDir\|accessKey\|secretKey" nextflow.config
   # expect: /opt/nextflow/bin/aws, s3://seqwell-dev/nf-work/, no keys
   ```
3. Check every process has its container:
   ```bash
   nextflow config -profile awsbatch | grep -A1 "withName:"
   ```
4. After changing an image, run `tests/check_containers.sh <PROCESS>` locally.
5. Run with `--dev` first. It runs 2 samples, and results go to `<analysis>_dev`.
6. Before using Nextflow ≥ 23.04, add `batch:TagResource` to `nextflow-svc` (see 5).
