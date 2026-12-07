param([Parameter(Mandatory = $true)][string]$ApkPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem
$resolved = (Resolve-Path -LiteralPath $ApkPath).Path
$archive = [IO.Compression.ZipFile]::OpenRead($resolved)
try {
    $requiredClasses = @(
        'Lio/flutter/plugins/GeneratedPluginRegistrant;',
        'Lio/flutter/plugins/sharedpreferences/SharedPreferencesPlugin;',
        'Lcom/github/dart_lang/jni/JniPlugin;',
        'Lcom/github/dart_lang/jni_flutter/JniFlutterPlugin;',
        'Lio/flutter/plugins/imagepicker/ImagePickerPlugin;',
        'Lcom/mr/flutter/plugin/filepicker/FilePickerPlugin;',
        'Lcom/example/notebook_pro/AndroidUpdateChannel;',
        'Lcom/example/notebook_pro/ApkUpdateValidator;',
        'Lcom/example/notebook_pro/UpdateFileProvider;',
        'Lcom/example/notebook_pro/VerifiedApkReaderKt;',
        'Lcom/example/notebook_pro/StylusMotionDispatcher;'
    )
    $found = @{}
    foreach ($entry in $archive.Entries | Where-Object { $_.FullName -match '^classes\d*\.dex$' }) {
        $inputStream = $entry.Open()
        $buffer = [IO.MemoryStream]::new()
        try {
            $inputStream.CopyTo($buffer)
            $dex = [Text.Encoding]::ASCII.GetString($buffer.ToArray())
            foreach ($descriptor in $requiredClasses) {
                if ($dex.Contains($descriptor)) { $found[$descriptor] = $true }
            }
        } finally { $inputStream.Dispose(); $buffer.Dispose() }
    }
    $missing = @($requiredClasses | Where-Object { !$found.ContainsKey($_) })
    if ($missing.Count -gt 0) { throw ('APK native registration/classes missing: ' + ($missing -join ', ')) }
    $libraries = @($archive.Entries | Where-Object { $_.FullName -match '^lib/' } | ForEach-Object FullName)
    foreach ($required in @('lib/arm64-v8a/libflutter.so', 'lib/arm64-v8a/libdartjni.so')) {
        if ($libraries -notcontains $required) { throw "Required native library missing: $required" }
    }
    if ($libraries | Where-Object { $_ -notmatch '^lib/arm64-v8a/' }) { throw 'Expected an ARM64-only APK.' }
    Write-Output 'PASS: compiled Android plugin registrant, required plugins, updater validation/provider classes, native pen-history replay, and ARM64 runtime/JNI libraries are present.'
} finally { $archive.Dispose() }
Write-Output ('SHA256: ' + (Get-FileHash -LiteralPath $resolved -Algorithm SHA256).Hash.ToLower())
