# The JDK and the Android SDK the Android app is built and tested with, for scripts/android.sh:
# the same in CI and on any machine with Docker, with nothing taken from the host. Built for
# linux/amd64, the only Linux the SDK's build tools are released for.
FROM eclipse-temurin:26.0.2.1_1-jdk-noble@sha256:9c0e8eddecccc0d5679b317b0c90fa7103ad25cae33df1c00280675eb681c7f8 AS jdk

FROM jdk AS sdk

# The SDK's command-line tools 23.0. The archive checked here also has the SHA-1 that Google's
# repository manifest gives for it (https://dl.google.com/android/repository/repository2-3.xml).
ADD --checksum=sha256:0877a1d048fe4a24efe2eff536ca4223f7adeb58648bb81909d33c446918cfa8 \
    https://dl.google.com/android/repository/commandlinetools-linux-16111833_latest.zip /tmp/tools.zip

# The platform the app compiles against (compileSdk in gradle/libs.versions.toml) and the build
# tools of the Android Gradle plugin's version. The JDK's jar unpacks the archive, without its
# file modes.
RUN mkdir --parents /opt/android-sdk/cmdline-tools \
    && cd /opt/android-sdk/cmdline-tools \
    && jar xf /tmp/tools.zip \
    && mv cmdline-tools latest \
    && chmod +x latest/bin/* \
    && (yes || true) | latest/bin/sdkmanager --sdk_root=/opt/android-sdk --licenses > /dev/null \
    && latest/bin/sdkmanager --sdk_root=/opt/android-sdk "platforms;android-37.0" "build-tools;36.0.0"

FROM jdk

ENV ANDROID_HOME=/opt/android-sdk
COPY --from=sdk /opt/android-sdk /opt/android-sdk

# Gradle's and Robolectric's downloads, kept in a volume between runs. The container runs as the
# host's user, who has no home directory here: the JVM is given one.
ENV GRADLE_USER_HOME=/gradle \
    ANDROID_USER_HOME=/gradle/android \
    JAVA_TOOL_OPTIONS=-Duser.home=/gradle/home \
    GRADLE_OPTS=-Dorg.gradle.daemon=false
RUN mkdir /gradle && chmod 1777 /gradle

WORKDIR /work/android
