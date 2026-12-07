param([string]$Flutter = 'flutter', [ValidateSet('release','debug')][string]$Mode = 'release')
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$flags = @('FLUTTER_WINDOWS', 'FLUTTER_LINUX', 'FLUTTER_MACOS')
$previous = @{}
foreach ($flag in $flags) { $previous[$flag] = [Environment]::GetEnvironmentVariable($flag, 'Process') }
Push-Location $root
try {
    # Only this Android-build process skips desktop tooling. No global Flutter
    # setting or Windows Developer Mode change is made. An explicit project/global
    # Flutter setting can override these SDK environment defaults; if so, pub must
    # still succeed rather than bypassing a plugin-generation error.
    foreach ($flag in $flags) { [Environment]::SetEnvironmentVariable($flag, 'false', 'Process') }
    & $Flutter pub get --enforce-lockfile
    if ($LASTEXITCODE -ne 0) { throw 'Dependency/plugin preparation failed. No APK will be built.' }
    $registrant = Join-Path $root 'android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java'
    if (!(Test-Path -LiteralPath $registrant)) { throw 'Flutter did not generate Android plugin registration.' }
    # Release mode is AOT-compiled with Flutter debug assertions/service removed.
    # Keep existing signing config: changing the key would prevent an in-place update.
    & $Flutter build apk "--$Mode" --target-platform android-arm64 --split-per-abi
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Android build failed.' }
    & (Join-Path $PSScriptRoot 'verify_android_apk.ps1') -ApkPath (Join-Path $root "build\app\outputs\flutter-apk\app-arm64-v8a-$Mode.apk")
} finally {
    foreach ($flag in $flags) { [Environment]::SetEnvironmentVariable($flag, $previous[$flag], 'Process') }
    Pop-Location
}
