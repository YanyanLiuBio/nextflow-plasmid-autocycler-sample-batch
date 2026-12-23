#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (C) 2026 seqWell
# Part of nextflow-plasmid-autocycler; see LICENSE for the full GPL-3.0 text.
#
# Release a new version of the pipeline.
#
#   ./release.sh 2.0.0              check, bump, commit and tag v2.0.0 (nothing is pushed)
#   ./release.sh 2.0.0 --dry-run    run the checks and show what would change; change nothing
#   ./release.sh 2.0.0 --push       also push the commit and the tag to GitHub
#   ./release.sh 2.0.0 --push --github-release
#                                   also create a GitHub release from the changelog (needs gh)
#
# What it does:
#   1. Checks: version format, on the release branch, clean working tree, in sync with
#      the remote, tag not used yet, version higher than the last release.
#   2. Pipeline checks: no AWS keys or work folders committed, config parses (default,
#      test and awsbatch profiles), test data folder exists, bin/ scripts are executable
#      and pass a syntax check.
#   3. Release: sets manifest.version in nextflow.config, turns the "## [Unreleased]"
#      section of CHANGELOG.md into "## [X.Y.Z] - date", commits "Release vX.Y.Z" and
#      makes an annotated tag vX.Y.Z whose message is that changelog section.
#
# Settings (environment variables): BRANCH (default main), REMOTE (default origin),
# NXF (nextflow command, default nextflow).
# Works with macOS bash 3.2.

set -euo pipefail

BRANCH=${BRANCH:-main}
REMOTE=${REMOTE:-origin}
NXF=${NXF:-nextflow}
CONFIG=nextflow.config
CHANGELOG=CHANGELOG.md

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
step()  { printf '\n== %s\n' "$*"; }
die()   { red "ERROR: $*" >&2; exit 1; }

usage() { sed -n '6,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

# ---- Arguments ----
VERSION=""; DRY_RUN=false; PUSH=false; GH_RELEASE=false
for arg in "$@"; do
    case $arg in
        --dry-run)        DRY_RUN=true ;;
        --push)           PUSH=true ;;
        --github-release) GH_RELEASE=true ;;
        -h|--help)        usage ;;
        -*)               die "unknown option: $arg" ;;
        *)                [ -z "$VERSION" ] && VERSION=${arg#v} || die "more than one version given" ;;
    esac
done
[ -n "$VERSION" ] || usage
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like 2.0.0 (got '$VERSION')"
$GH_RELEASE && ! $PUSH && die "--github-release needs --push"
TAG="v$VERSION"
TODAY=$(date +%Y-%m-%d)

# version_gt A B: true if A > B (both X.Y.Z)
version_gt() {
    local IFS=.
    local a=($1) b=($2) i
    for i in 0 1 2; do
        (( 10#${a[i]} > 10#${b[i]} )) && return 0
        (( 10#${a[i]} < 10#${b[i]} )) && return 1
    done
    return 1
}

# ---- 1. Repository checks ----
step "Repository"
cd "$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"
[ -f "$CONFIG" ] && [ -f main.nf ] || die "run this from the pipeline repository ($CONFIG and main.nf not found)"

current_branch=$(git rev-parse --abbrev-ref HEAD)
[ "$current_branch" = "$BRANCH" ] || die "on branch '$current_branch'; releases are made from '$BRANCH' (set BRANCH=... to change)"

[ -z "$(git status --porcelain)" ] || { git status --short; die "working tree has uncommitted changes; commit or stash them first"; }

git fetch --quiet --tags "$REMOTE" || die "cannot reach remote '$REMOTE'"
if git rev-parse --verify --quiet "$REMOTE/$BRANCH" >/dev/null; then
    behind=$(git rev-list --count "HEAD..$REMOTE/$BRANCH")
    [ "$behind" -eq 0 ] || die "$BRANCH is $behind commit(s) behind $REMOTE/$BRANCH; run: git pull"
fi

git rev-parse --verify --quiet "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists"

last_tag=$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' | sed 's/^v//' | while read -r t; do echo "$t"; done | {
    best=""
    while read -r t; do
        if [ -z "$best" ] || version_gt "$t" "$best"; then best=$t; fi
    done
    echo "$best"
})
if [ -n "$last_tag" ]; then
    version_gt "$VERSION" "$last_tag" || die "$VERSION is not higher than the last release v$last_tag"
    echo "last release: v$last_tag -> new: $TAG"
else
    echo "no earlier release tags -> new: $TAG"
fi
green "ok"

# ---- 2. Pipeline checks ----
step "Pipeline checks"

# AWS keys: only empty or '*' placeholders may be committed
if git grep -nE 'AKIA[0-9A-Z]{16}' -- . >/dev/null 2>&1; then
    git grep -nE 'AKIA[0-9A-Z]{16}' -- . | sed 's/AKIA[0-9A-Z]*/AKIA…/' >&2
    die "an AWS access key ID is committed (see above); remove it and rotate the key"
fi
bad_keys=$(git grep -nE '(accessKey|secretKey)[[:space:]]*=' -- '*.config' | grep -vE "=[[:space:]]*['\"](\*)?['\"]" || true)
[ -z "$bad_keys" ] || { echo "$bad_keys" | sed -E "s/(=[[:space:]]*['\"]).*/\1…/" >&2; die "AWS keys in config (see above); use '*' placeholders or remove them"; }
echo "no AWS keys committed"

# Run files that must never be committed
junk=$(git ls-files | grep -E '(^|/)(work|\.nextflow)/|\.nextflow\.log|\.nextflow\.pid|(^|/)\.DS_Store$' || true)
[ -z "$junk" ] || { echo "$junk" | head >&2; die "run files are committed (see above); git rm --cached them and add to .gitignore"; }
echo "no work/, .nextflow or log files committed"

# Config parses for each profile (catches syntax errors and broken profile settings)
if command -v "$NXF" >/dev/null 2>&1; then
    for profile in "" test awsbatch; do
        if [ -n "$profile" ]; then out=$("$NXF" config -profile "$profile" 2>&1) || { echo "$out" >&2; die "nextflow config -profile $profile failed"; }
        else out=$("$NXF" config 2>&1) || { echo "$out" >&2; die "nextflow config failed"; }; fi
    done
    echo "config parses (default, test, awsbatch)"

    # The test profile's input must exist in the repository
    test_input=$("$NXF" config -profile test 2>/dev/null | sed -nE "s/^[[:space:]]*input = '(.*)'/\1/p" | head -1)
    if [ -n "$test_input" ] && [[ $test_input != s3://* ]]; then
        [ -e "$test_input" ] || ls $test_input >/dev/null 2>&1 || die "test profile input '$test_input' does not exist"
        echo "test profile input exists: $test_input"
    fi
else
    red "warning: '$NXF' not found; config checks skipped (set NXF=/path/to/nextflow)"
fi

# bin/ scripts: executable (Nextflow calls them by name) and syntax-valid
for f in bin/*; do
    [ -f "$f" ] || continue
    [ -x "$f" ] || die "$f is not executable; run: chmod +x $f && git add $f"
    case $f in
        *.sh) bash -n "$f" || die "syntax error in $f" ;;
        *.py) python3 -c "import ast,sys; ast.parse(open(sys.argv[1]).read())" "$f" || die "syntax error in $f" ;;
    esac
done
echo "bin/ scripts executable and syntax-valid"

# Changelog must have notes for this release
[ -f "$CHANGELOG" ] || die "$CHANGELOG not found"
grep -q '^## \[Unreleased\]' "$CHANGELOG" || die "$CHANGELOG has no '## [Unreleased]' section"
# the section's text, without leading/trailing blank lines
notes=$(awk '/^## \[Unreleased\]/{f=1; next} /^## \[/{f=0} f' "$CHANGELOG" \
        | awk 'NF{started=1} started' | awk '{a[NR]=$0} NF{last=NR} END{for(i=1;i<=last;i++) print a[i]}')
[ -n "$notes" ] || die "the '## [Unreleased]' section of $CHANGELOG is empty; describe the changes first"
green "ok"

# ---- 3. Release ----
step "Release notes for $TAG"
echo "$notes"

old_version=$(sed -nE "s/^[[:space:]]*version[[:space:]]*=[[:space:]]*'([^']*)'.*/\1/p" "$CONFIG" | head -1)
if $DRY_RUN; then
    step "Dry run: nothing changed"
    echo "would set manifest.version ${old_version:-<none>} -> $VERSION in $CONFIG"
    echo "would rename '## [Unreleased]' to '## [$VERSION] - $TODAY' in $CHANGELOG"
    echo "would commit 'Release $TAG' and tag $TAG"
    $PUSH && echo "would push $BRANCH and $TAG to $REMOTE"
    exit 0
fi

step "Updating files"
grep -qE "^[[:space:]]*version[[:space:]]*=" "$CONFIG" || die "no manifest 'version = ...' line in $CONFIG"
perl -0pi -e "s/(manifest\s*\{.*?\n\s*version\s*=\s*)'[^']*'/\${1}'$VERSION'/s" "$CONFIG"
grep -q "version.*'$VERSION'" "$CONFIG" || die "could not set the version in $CONFIG"
echo "$CONFIG: manifest.version ${old_version:-<none>} -> $VERSION"

perl -pi -e "s/^## \[Unreleased\].*/## [Unreleased]\n\n## [$VERSION] - $TODAY/" "$CHANGELOG"
echo "$CHANGELOG: [Unreleased] -> [$VERSION] - $TODAY"

git add "$CONFIG" "$CHANGELOG"
git commit --quiet -m "Release $TAG"
printf '%s\n\n%s\n' "$TAG" "$notes" | git tag -a --cleanup=verbatim "$TAG" -F -
green "committed 'Release $TAG' and tagged $TAG"

if $PUSH; then
    step "Pushing"
    git push "$REMOTE" "$BRANCH"
    git push "$REMOTE" "$TAG"
    if $GH_RELEASE; then
        command -v gh >/dev/null 2>&1 || die "gh (GitHub CLI) not found; the tag is pushed, make the release on GitHub instead"
        notes_file="./release_notes_$TAG.md"
        echo "$notes" > "$notes_file"
        gh release create "$TAG" --title "$TAG" --notes-file "$notes_file"
        rm -f "$notes_file"
    fi
    green "released $TAG"
else
    step "Not pushed yet. Check, then push with:"
    echo "  git show --stat HEAD"
    echo "  git push $REMOTE $BRANCH && git push $REMOTE $TAG"
    echo "To undo before pushing:"
    echo "  git tag -d $TAG && git reset --hard HEAD~1"
fi
