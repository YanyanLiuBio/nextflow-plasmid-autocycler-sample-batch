#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
#
# Check that every container in nextflow.config can run its process:
#   - the image has a linux/amd64 build (needed on AWS Batch)
#   - bash and ps are present (Nextflow needs bash to run tasks, ps for task metrics)
#   - the tools, Python modules and R packages that the process uses are present
#
# Usage (from the pipeline folder, Docker running):
#   tests/check_containers.sh                 # check all processes
#   tests/check_containers.sh MEDAKA FIX_START   # check some processes
#
# Writes container_check.tsv and container_check.log to the current folder.
# Set NXF=/path/to/nextflow if nextflow is not on PATH.
# Works with macOS's bash 3.2 (no associative arrays).

set -uo pipefail

NXF=${NXF:-nextflow}
PIPELINE_DIR=$(cd "$(dirname "$0")/.." && pwd)
OUT_TSV=container_check.tsv
OUT_LOG=container_check.log

# What each process needs inside its container.
#   cmd:X  command on PATH     py:X  Python module (python3)
#   r:X    R package           env:X  environment variable pointing at a non-empty folder
COMMON="cmd:bash cmd:ps cmd:awk cmd:sed cmd:grep"
requirements() {
    case $1 in
        BAM_TO_FASTQ)      echo "cmd:samtools cmd:gzip" ;;
        NANOSTAT)          echo "cmd:NanoStat cmd:tr" ;;
        AUTOCYCLER)        echo "cmd:autocycler cmd:parallel cmd:nice cmd:python3
                                 cmd:myloasm cmd:miniasm cmd:minipolish cmd:minimap2 cmd:flye
                                 cmd:metaMDBG cmd:plassembler env:PLASSEMBLER_DB" ;;
        ASSEMBLER_SUMMARY) echo "cmd:python3" ;;
        ASSEMBLY_REPORT)   echo "cmd:python3" ;;
        MEDAKA)            echo "cmd:medaka_consensus cmd:medaka cmd:minimap2 cmd:samtools" ;;
        FIX_START)         echo "cmd:python3 py:hashlib" ;;
        MINIMAP2)          echo "cmd:minimap2 cmd:samtools" ;;
        PYSAMSTATS)        echo "cmd:pysamstats" ;;
        PLOT_COVERAGE)     echo "cmd:python3 py:matplotlib" ;;
        PLANNOTATE)        echo "cmd:plannotate" ;;
        PLASMIDMAP)        echo "cmd:Rscript r:plasmapR r:dplyr r:ggplot2 r:purrr" ;;
        *)                 echo "" ;;
    esac
}

# Runs inside the container with plain sh, so it still reports if bash is missing.
# Prints "<check><TAB>OK|MISSING" per requirement.
INNER='
for item in "$@"; do
    kind=${item%%:*}; name=${item#*:}
    case $kind in
        cmd) command -v "$name" >/dev/null 2>&1 ;;
        py)  python3 -c "import $name" >/dev/null 2>&1 ;;
        r)   Rscript -e "suppressMessages(library($name))" >/dev/null 2>&1 ;;
        env) eval "d=\${$name:-}"; [ -n "$d" ] && [ -n "$(ls -A "$d" 2>/dev/null)" ] ;;
    esac
    if [ $? -eq 0 ]; then printf "%s\tOK\n" "$item"; else printf "%s\tMISSING\n" "$item"; fi
done
'

command -v docker >/dev/null || { echo "docker not found" >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }

# process<TAB>image, from the resolved config
containers=$(cd "$PIPELINE_DIR" && "$NXF" config -flat 2>/dev/null \
    | sed -n "s/^process\.'withName:\([A-Za-z0-9_]*\)'\.container = '\(.*\)'$/\1	\2/p")
[ -n "$containers" ] || { echo "No containers found (is '$NXF config' working?)" >&2; exit 1; }

printf "process\timage\tcheck\tresult\n" > "$OUT_TSV"
: > "$OUT_LOG"
n_fail=0

while IFS=$'\t' read -r proc image; do
    if [ $# -gt 0 ] && ! printf '%s\n' "$@" | grep -qx "$proc"; then continue; fi
    echo "== $proc  ($image)"

    reqs="$COMMON $(requirements "$proc")"
    [ -n "$(requirements "$proc")" ] || echo "   note: no tool list for $proc in this script; checking common commands only"

    # A pull restricted to linux/amd64 fails if the image has no amd64 build.
    if docker pull --platform linux/amd64 "$image" >> "$OUT_LOG" 2>&1; then
        arch=$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image" 2>/dev/null)
        if [ "$arch" = "linux/amd64" ]; then res=OK; else res="MISSING (local copy is $arch)"; fi
    else
        res="MISSING (no linux/amd64 build, or pull failed; see $OUT_LOG)"
    fi
    printf "%s\t%s\t%s\t%s\n" "$proc" "$image" "platform:linux/amd64" "$res" >> "$OUT_TSV"
    echo "   platform:linux/amd64  $res"
    case $res in OK) ;; *) n_fail=$((n_fail + 1)); continue ;; esac

    # Same user mapping as the pipeline (docker.runOptions), so permission problems show up too.
    # shellcheck disable=SC2086
    if ! out=$(docker run --rm --platform linux/amd64 --entrypoint "" -u "$(id -u):$(id -g)" \
                 "$image" sh -c "$INNER" check $reqs 2>> "$OUT_LOG"); then
        echo "   could not start the container with sh; see $OUT_LOG"
    fi
    for item in $reqs; do
        r=$(printf '%s\n' "$out" | awk -F'\t' -v i="$item" '$1 == i {print $2}')
        r=${r:-MISSING (container did not run)}
        printf "%s\t%s\t%s\t%s\n" "$proc" "$image" "$item" "$r" >> "$OUT_TSV"
        if [ "$r" != OK ]; then
            n_fail=$((n_fail + 1))
            echo "   $item  $r"
        fi
    done
done <<< "$containers"

echo
echo "Full results: $OUT_TSV   (docker output: $OUT_LOG)"
if [ "$n_fail" -gt 0 ]; then
    echo "$n_fail check(s) failed:"
    awk -F'\t' 'NR > 1 && $4 != "OK" {printf "  %-18s %-22s %s\n", $1, $3, $4}' "$OUT_TSV"
    exit 1
fi
echo "All containers passed."
