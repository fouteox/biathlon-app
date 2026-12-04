#!/bin/bash
# Runs Gradle for the Android app in a container: the JDK and the Android SDK come from
# android/Dockerfile, and the host only needs Docker. The CI's Android job runs this script too.
#
#   scripts/android.sh                         lint, the tests and the release bundle, as in CI
#   scripts/android.sh :app:testDebugUnitTest  any other Gradle arguments
#
# Gradle's downloads stay in the biathlon-android-gradle volume between runs. On an Apple
# silicon Mac the container is emulated (linux/amd64), as the SDK's build tools need.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
image=biathlon-android

docker build --platform linux/amd64 --tag "$image" - < "$root/android/Dockerfile"

[ $# -gt 0 ] || set -- check :app:bundleRelease

# The whole repository, as the build reads Configs/, Shared/ and BiathlonKit's fixtures; as the
# host's user, so that what the build writes belongs to them.
exec docker run --rm --platform linux/amd64 \
  --user "$(id -u):$(id -g)" \
  --volume "$root:/work" \
  --volume biathlon-android-gradle:/gradle \
  "$image" ./gradlew "$@"
