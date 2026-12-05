#!/bin/bash
# Says which of the CI's jobs a change can affect, from the paths it touches: one path per line on
# the standard input, and one `job=true` or `job=false` line per job on the standard output, the
# outputs of the "changes" job of .github/workflows/ci.yml.
#
#   git diff --name-only --no-renames HEAD^1 HEAD | scripts/ci-jobs.sh
#   scripts/ci-jobs.sh --all                                             every job, as on main
#
# A job is left out only when it reads none of the paths. The lists below name what a job does
# not read, never what it reads: a path they do not know, a new directory or this script, runs
# every job. No path at all runs every job too.
set -euo pipefail

jobs=(kit ios android server)

# Succeeds when the job reads the path.
reads() {
  local job=$1 path=$2

  # What no job builds or tests: the documentation, the settings GitHub reads by itself and the
  # workflows that are not the CI's.
  case "$path" in
    docs/* | README.md | scripts/cloud-setup.sh | \
      .github/dependabot.yml | .github/rulesets/* | \
      .github/workflows/codex-gate.yml | .github/workflows/release-android.yml)
      return 1
      ;;
  esac

  case "$job" in
    # BiathlonKit's tests, in the swift image (scripts/swift.sh): the package has no dependency
    # and reads nothing outside Packages/BiathlonKit.
    kit)
      case "$path" in
        App/* | Shared/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | \
          Biathlon.xcodeproj/* | Configs/* | android/* | server/* | \
          scripts/android.sh | scripts/server.sh | \
          .github/actions/server-setup/* | .github/workflows/deploy-server.yml)
          return 1
          ;;
      esac
      ;;
    # The Xcode project's folders are App, Shared, Widgets, the two test bundles, Configs and
    # Packages/BiathlonKit (Biathlon.xcodeproj/project.xcproj): nothing of Android's or the
    # server's, and none of the scripts, which run containers.
    ios)
      case "$path" in
        android/* | server/* | \
          scripts/android.sh | scripts/server.sh | scripts/swift.sh | \
          .github/actions/server-setup/* | .github/workflows/deploy-server.yml)
          return 1
          ;;
      esac
      ;;
    # Outside android/, Gradle reads Configs/, the String Catalog in Shared/ and BiathlonKit's
    # fixtures (android/app/build.gradle.kts, android/kit/build.gradle.kts): the rest of
    # Packages/BiathlonKit/Tests runs it too, its sources do not.
    android)
      case "$path" in
        App/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | Biathlon.xcodeproj/* | \
          Packages/BiathlonKit/Sources/* | server/* | \
          scripts/server.sh | scripts/swift.sh | \
          .github/actions/server-setup/* | .github/workflows/deploy-server.yml)
          return 1
          ;;
      esac
      ;;
    # Outside server/, the tests read the Xcode project file, the String Catalog in Shared/ and
    # BiathlonKit's fixtures (server/test). The deploy workflow and its setup action run the same
    # checks on main: a change to them runs the job as well.
    server)
      case "$path" in
        App/* | Widgets/* | BiathlonTests/* | BiathlonUITests/* | Configs/* | \
          Packages/BiathlonKit/Sources/* | android/* | \
          scripts/android.sh | scripts/swift.sh)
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
