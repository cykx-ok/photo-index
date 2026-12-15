#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT

if command -v kotlinc >/dev/null 2>&1; then
  compiler=kotlinc
else
  curl -fsSL --retry 3 https://github.com/JetBrains/kotlin/releases/download/v2.2.21/kotlin-compiler-2.2.21.zip -o "$temp/kotlin.zip"
  unzip -q "$temp/kotlin.zip" -d "$temp"
  compiler="$temp/kotlinc/bin/kotlinc"
fi

maven=https://repo.maven.apache.org/maven2
curl -fsSL --retry 3 "$maven/junit/junit/4.13.2/junit-4.13.2.jar" -o "$temp/junit.jar"
curl -fsSL --retry 3 "$maven/org/hamcrest/hamcrest-core/1.3/hamcrest-core-1.3.jar" -o "$temp/hamcrest.jar"
dependencies="$temp/junit.jar:$temp/hamcrest.jar"
package=com/photoindex/photo_index_app

"$compiler" -jvm-target 17 -cp "$dependencies" -include-runtime -d "$temp/tests.jar" \
  "$root/android/app/src/main/kotlin/$package/BackupArchive.kt" \
  "$root/android/app/src/test/kotlin/$package/BackupArchiveTest.kt"
java -cp "$temp/tests.jar:$dependencies" org.junit.runner.JUnitCore com.photoindex.photo_index_app.BackupArchiveTest
