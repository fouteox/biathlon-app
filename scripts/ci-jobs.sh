#!/bin/bash
# Says which of the CI's jobs a change can affect, from the paths it touches: one path per line on
# the standard input, and one `job=true` or `job=false` line per job on the standard output, the
# outputs of the "changes" job of .github/workflows/ci.yml.
#
#   git diff --name-only --no-renames HEAD^1 HEAD | scripts/ci-jobs.sh
#   scripts/ci-jobs.sh --all                     every job, when there is no commit to compare with
#
# A job is left out only when it reads none of the paths. The lists below name what a job does
# not read, never what it reads: a path they do not know, a new directory or this script, runs
# every job. No path at all runs every job too.
set -euo pipefail

jobs=(kit ios server deploy)

# Succeeds when the job reads the path.
reads() {
  local job=$1 path=$2

  # What no job builds or tests: the documentation, the settings GitHub reads by itself and the
  # workflows that are not the CI's.
  case "$path" in
    docs/* | README.md | scripts/cloud-setup.sh | \
      .github/dependabot.yml | .github/rulesets/* | .github/workflows/codex-gate.yml)
      return 1
      ;;
  esac

  case "$job" in
    # BiathlonKit's tests, in the swift image (scripts/swift.sh): the package has no dependency
    # and reads nothing outside Packages/BiathlonKit.
    kit)
      case "$path" in
        App/* | Shared/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | \
          Biathlon.xcodeproj/* | Configs/* | ci_scripts/* | server/* | scripts/server.sh)
          return 1
          ;;
      esac
      ;;
    # The Xcode project's folders are App, Shared, Widgets, the two test bundles, Configs and
    # Packages/BiathlonKit (Biathlon.xcodeproj/project.xcproj), and ci_scripts writes its server
    # address: nothing of the server's, and none of the scripts, which run containers. Nor
    # BiathlonKit's tests, which the kit job runs: the CI's test plans (Configs/CI-*.xctestplan)
    # leave them out, and do not build them. The UI tests' job runs on this job's build, so this
    # answer stands for both.
    ios)
      case "$path" in
        server/* | scripts/server.sh | scripts/swift.sh | Packages/BiathlonKit/Tests/*)
          return 1
          ;;
      esac
      ;;
    # Outside server/, the tests read the Xcode project file, the String Catalog in Shared/ and
    # BiathlonKit's fixtures (server/test).
    server)
      case "$path" in
        App/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | Configs/* | ci_scripts/* | \
          Packages/BiathlonKit/Sources/* | scripts/swift.sh)
          return 1
          ;;
      esac
      ;;
    # The Worker's deployment, on main (npm run deploy, through scripts/server.sh): what only the
    # server's tests read outside server/, the String Catalog, the Xcode project file and
    # BiathlonKit's fixtures, changes nothing that is deployed.
    deploy)
      case "$path" in
        App/* | Shared/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | Configs/* | \
          ci_scripts/* | Biathlon.xcodeproj/* | Packages/* | scripts/swift.sh)
          return 1
          ;;
      esac
      ;;
  esac
  return 0
}

# The jobs a path was found for, between spaces.
affected=" "
if [ "${1:-}" = --all ]; then
  affected=" ${jobs[*]} "
else
  paths=0
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    paths=$((paths + 1))
    for job in "${jobs[@]}"; do
      if reads "$job" "$path"; then affected="$affected$job "; fi
    done
  done
  if [ "$paths" -eq 0 ]; then affected=" ${jobs[*]} "; fi
fi

for job in "${jobs[@]}"; do
  case "$affected" in
    *" $job "*) echo "$job=true" ;;
    *) echo "$job=false" ;;
  esac
done
