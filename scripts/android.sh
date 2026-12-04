#!/bin/bash
# Runs Gradle for the Android app in a container: the JDK and the Android SDK come from
# android/Dockerfile, and the host only needs Docker. The CI's Android job runs this script too.
#
#   scripts/android.sh                         lint, the tests and the release bundle, as in CI
#   scripts/android.sh :app:testDebugUnitTest  any other Gradle arguments
#
# Gradle's downloads stay in the biathlon-android-gradle volume between runs, or in the directory
# that ANDROID_GRADLE_HOME names, which the CI keeps in its cache. On an Apple silicon Mac the
# container is emulated (linux/amd64), as the SDK's build tools need.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
image=biathlon-android
gradle_home="${ANDROID_GRADLE_HOME:-biathlon-android-gradle}"

# A directory of the host's: created here, or Docker would create it as root's.
case "$gradle_home" in /*) mkdir -p "$gradle_home" ;; esac

docker build --platform linux/amd64 --tag "$image" - < "$root/android/Dockerfile"

[ $# -gt 0 ] || set -- check :app:bundleRelease

# The whole repository, as the build reads Configs/, Shared/ and BiathlonKit's fixtures; as the
# host's user, so that what the build writes belongs to them.
exec docker run --rm --platform linux/amd64 \
  --user "$(id -u):$(id -g)" \
  --volume "$root:/work" \
  --volume "$gradle_home:/gradle" \
  "$image" ./gradlew "$@"
