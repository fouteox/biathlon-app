# The JDK and the Android SDK the Android app is built and tested with, for scripts/android.sh:
# the same in CI and on any machine with Docker, with nothing taken from the host. Built for
# linux/amd64, the only Linux the SDK's build tools are released for.
FROM eclipse-temurin:25.0.5_8-jdk-noble@sha256:3c35c595580ae3342eb34e5832e8e516ded8e767efa4a5fe61b8644d44847b8e

# The SDK's command-line tools 23.0, with the checksum of Google's repository manifest
# (https://dl.google.com/android/repository/repository2-3.xml).
ARG CMDLINE_TOOLS=16111833
ARG CMDLINE_TOOLS_SHA1=e025545c62a8e64c7559119566a569fb1dec5f60

ENV ANDROID_HOME=/opt/android-sdk

# The platform the app compiles against (compileSdk in gradle/libs.versions.toml) and the build
# tools of the Android Gradle plugin's version. The JDK's jar unpacks the archive, without its
# file modes.
RUN curl --fail --silent --show-error --location --output /tmp/tools.zip \
        "https://dl.google.com/android/repository/commandlinetools-linux-${CMDLINE_TOOLS}_latest.zip" \
    && echo "${CMDLINE_TOOLS_SHA1}  /tmp/tools.zip" | sha1sum --check - \
    && mkdir --parents "$ANDROID_HOME/cmdline-tools" \
    && cd "$ANDROID_HOME/cmdline-tools" \
    && jar xf /tmp/tools.zip \
    && mv cmdline-tools latest \
    && chmod +x latest/bin/* \
    && rm /tmp/tools.zip \
    && (yes || true) | latest/bin/sdkmanager --sdk_root="$ANDROID_HOME" --licenses > /dev/null \
    && latest/bin/sdkmanager --sdk_root="$ANDROID_HOME" "platforms;android-37.0" "build-tools;36.0.0"

# Gradle's and Robolectric's downloads, kept in a volume between runs. The container runs as the
# host's user, who has no home directory here: the JVM is given one.
ENV GRADLE_USER_HOME=/gradle \
    ANDROID_USER_HOME=/gradle/android \
    JAVA_TOOL_OPTIONS=-Duser.home=/gradle/home \
    GRADLE_OPTS=-Dorg.gradle.daemon=false
RUN mkdir /gradle && chmod 1777 /gradle

WORKDIR /work/android
