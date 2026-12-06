[CmdletBinding(PositionalBinding=$false)]
param(
    [string]$VersionName = "",
    [string]$Notes = "",
    [string[]]$Points = @(),
    [string]$GithubRepo = "kumardevanshu7/SlideNotes",
    [string]$LiveSiteBaseUrl = "https://slidenotes.vercel.app",
    [switch]$SkipIncrement
)

$ErrorActionPreference = "Stop"
$RepoRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $RepoRoot

Write-Host "=== Slide Notes OTA Release Builder ===" -ForegroundColor Cyan

# 1. Read & increment version in pubspec.yaml
$PubspecPath = Join-Path $RepoRoot "pubspec.yaml"
if (-not (Test-Path $PubspecPath)) {
    throw "pubspec.yaml not found at $PubspecPath"
}

$pubspecRaw = Get-Content -Path $PubspecPath -Raw
$versionMatch = [regex]::Match($pubspecRaw, "(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$")
if (-not $versionMatch.Success) {
    throw "Could not parse 'version: x.y.z+code' in pubspec.yaml"
}

$oldVersionName = $versionMatch.Groups[1].Value
$oldVersionCode = [int]$versionMatch.Groups[2].Value

if ($SkipIncrement) {
    $newVersionCode = $oldVersionCode
    $newVersionName = if ([string]::IsNullOrWhiteSpace($VersionName)) { $oldVersionName } else { $VersionName.Trim() }
} else {
    $newVersionCode = $oldVersionCode + 1
    if ([string]::IsNullOrWhiteSpace($VersionName)) {
        $parts = $oldVersionName.Split('.')
        $patch = [int]$parts[2] + 1
        $newVersionName = "$($parts[0]).$($parts[1]).$patch"
    } else {
        $newVersionName = $VersionName.Trim()
    }
}

if ($newVersionName -notmatch '^\d+\.\d+\.\d+$') {
    throw "Invalid VersionName '$newVersionName'. Expected semantic version like '1.1.0'."
}

$updatedPubspec = [regex]::Replace(
    $pubspecRaw,
    "(?m)^version:\s*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+\s*$",
    "version: $newVersionName+$newVersionCode",
    1
)
[System.IO.File]::WriteAllText($PubspecPath, $updatedPubspec, (New-Object System.Text.UTF8Encoding $false))
Write-Host "Version set to $newVersionName ($newVersionCode) [was $oldVersionName ($oldVersionCode)]" -ForegroundColor Green

# Keep android/local.properties in sync if present
$localPropsPath = Join-Path $RepoRoot "android\local.properties"
if (Test-Path $localPropsPath) {
    $lpContent = Get-Content -Path $localPropsPath -Raw
    if ($lpContent -match "(?m)^flutter\.versionCode=") {
        $lpContent = [regex]::Replace($lpContent, "(?m)^flutter\.versionCode=.*$", "flutter.versionCode=$newVersionCode")
    } else {
        $lpContent += "`r`nflutter.versionCode=$newVersionCode"
    }
    if ($lpContent -match "(?m)^flutter\.versionName=") {
        $lpContent = [regex]::Replace($lpContent, "(?m)^flutter\.versionName=.*$", "flutter.versionName=$newVersionName")
    } else {
        $lpContent += "`r`nflutter.versionName=$newVersionName"
    }
    [System.IO.File]::WriteAllText($localPropsPath, $lpContent, (New-Object System.Text.UTF8Encoding $false))
}

# 2. Ensure compatible JDK 11 for Gradle 7.5 if installed locally
$jdk11Candidates = @("C:\PROGRA~1\Java\JDK-11~1.16")
$javaDir = "C:\Program Files\Java"
if (Test-Path $javaDir) {
    $found = Get-ChildItem -Path $javaDir -Directory -Filter "jdk-11*" | Sort-Object Name -Descending | Select-Object -First 1
    if ($found) { $jdk11Candidates += $found.FullName }
}
foreach ($jdk in $jdk11Candidates) {
    if (Test-Path (Join-Path $jdk "bin\java.exe")) {
        $env:JAVA_HOME = $jdk
        $env:Path = "$jdk\bin;$env:Path"
        $jdkForward = $jdk.Replace('\', '/')
        $env:GRADLE_OPTS = "-Dorg.gradle.java.home=$jdkForward -Dorg.gradle.daemon=false"
        Write-Host "Using JDK 11 for Gradle build: $jdk" -ForegroundColor DarkGray
        break
    }
}

# 3. Build hardened signed release APK (:app:assembleRelease via Flutter)
New-Item -ItemType Directory -Force -Path (Join-Path $RepoRoot "build\debug-info") | Out-Null
$dartDefines = @("--dart-define=GITHUB_REPO=$GithubRepo")
if (-not [string]::IsNullOrWhiteSpace($LiveSiteBaseUrl)) {
    $cleanSite = $LiveSiteBaseUrl.Trim().TrimEnd('/')
    $dartDefines += "--dart-define=LIVE_SITE_URL=$cleanSite"
}

Write-Host "Building release APK (R8 + Dart obfuscation)..." -ForegroundColor Yellow
& flutter build apk --release `
    --obfuscate `
    --split-debug-info=build/debug-info `
    --build-name=$newVersionName `
    --build-number=$newVersionCode `
    @dartDefines

if ($LASTEXITCODE -ne 0) {
    throw "flutter build apk --release failed with exit code $LASTEXITCODE"
}

$sourceApk = Join-Path $RepoRoot "build\app\outputs\flutter-apk\app-release.apk"
if (-not (Test-Path $sourceApk)) {
    throw "Built APK missing at $sourceApk"
}

# 4. Copy APK to public/apk/, apk/, and root convenience copy
$publicApkDir = Join-Path $RepoRoot "public\apk"
$rootApkDir = Join-Path $RepoRoot "apk"
New-Item -ItemType Directory -Force -Path $publicApkDir | Out-Null
New-Item -ItemType Directory -Force -Path $rootApkDir | Out-Null

$publicApkPath = Join-Path $publicApkDir "SlideNotes.apk"
$mirrorApkPath = Join-Path $rootApkDir "SlideNotes.apk"
$convenienceApkPath = Join-Path $RepoRoot "SlideNotes.apk"

Copy-Item -Path $sourceApk -Destination $publicApkPath -Force
Copy-Item -Path $sourceApk -Destination $mirrorApkPath -Force
Copy-Item -Path $sourceApk -Destination $convenienceApkPath -Force
Write-Host "Copied signed APK to public/apk/SlideNotes.apk and apk/SlideNotes.apk" -ForegroundColor Green

# 5. Update cumulative version.json in both public/apk/ and apk/
$publicManifestPath = Join-Path $publicApkDir "version.json"
$mirrorManifestPath = Join-Path $rootApkDir "version.json"
$nowUtc = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")

$resolvedNotes = if ([string]::IsNullOrWhiteSpace($Notes)) {
    "Slide Notes v$newVersionName (build $newVersionCode)"
} else {
    $Notes.Trim()
}

$resolvedPoints = @()
if ($Points.Count -gt 0) {
    $resolvedPoints = $Points | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
}
if ($resolvedPoints.Count -eq 0) {
    $resolvedPoints = @($resolvedNotes)
}

$existingReleases = @()
$seedManifest = if (Test-Path $publicManifestPath) { $publicManifestPath } elseif (Test-Path $mirrorManifestPath) { $mirrorManifestPath } else { $null }
if ($seedManifest) {
    try {
        $parsedExisting = [System.IO.File]::ReadAllText($seedManifest, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        if ($parsedExisting.releases) {
            foreach ($item in $parsedExisting.releases) {
                if ([int]$item.versionCode -ne $newVersionCode) {
                    $existingReleases += [ordered]@{
                        versionCode = [int]$item.versionCode
                        versionName = [string]$item.versionName
                        updatedAt   = [string]$item.updatedAt
                        points      = @($item.points | ForEach-Object { [string]$_ })
                    }
                }
            }
        }
    } catch {
        Write-Warning "Existing version.json could not be parsed; starting fresh release history."
    }
}

$newEntry = [ordered]@{
    versionCode = $newVersionCode
    versionName = $newVersionName
    updatedAt   = $nowUtc
    points      = @($resolvedPoints)
}

# Prepend new release and preserve up to 25 previous releases (26 total entries)
$allReleases = @($newEntry) + @($existingReleases | Select-Object -First 25)

function Write-Manifest([string]$TargetPath, [string]$ApkUrlValue) {
    $payload = [ordered]@{
        versionCode = $newVersionCode
        versionName = $newVersionName
        apkUrl      = $ApkUrlValue
        notes       = $resolvedNotes
        updatedAt   = $nowUtc
        releases    = $allReleases
    }
    $json = $payload | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($TargetPath, ($json + "`n"), (New-Object System.Text.UTF8Encoding $false))
}

$primaryPublicApkUrl = if (-not [string]::IsNullOrWhiteSpace($LiveSiteBaseUrl)) {
    "$($LiveSiteBaseUrl.Trim().TrimEnd('/'))/apk/SlideNotes.apk"
} else {
    "https://raw.githubusercontent.com/$GithubRepo/main/public/apk/SlideNotes.apk"
}
$mirrorRawApkUrl = if (-not [string]::IsNullOrWhiteSpace($LiveSiteBaseUrl)) {
    "$($LiveSiteBaseUrl.Trim().TrimEnd('/'))/apk/SlideNotes.apk"
} else {
    "https://raw.githubusercontent.com/$GithubRepo/main/apk/SlideNotes.apk"
}

Write-Manifest -TargetPath $publicManifestPath -ApkUrlValue $primaryPublicApkUrl
Write-Manifest -TargetPath $mirrorManifestPath -ApkUrlValue $mirrorRawApkUrl
Write-Host "Updated public/apk/version.json and apk/version.json (history entries: $($allReleases.Count))" -ForegroundColor Green

# 6. Locate Android build-tools and verify signing + archive metadata
$sdkCandidates = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, (Join-Path $env:LOCALAPPDATA "Android\Sdk")) |
    Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Test-Path $_) }

$buildToolsDir = $null
foreach ($sdk in $sdkCandidates) {
    $btParent = Join-Path $sdk "build-tools"
    if (Test-Path $btParent) {
        $latestBt = Get-ChildItem -Path $btParent -Directory | Sort-Object Name -Descending | Select-Object -First 1
        if ($latestBt) {
            $buildToolsDir = $latestBt.FullName
            break
        }
    }
}

if (-not $buildToolsDir) {
    Write-Warning "Android SDK build-tools not found; skipping apksigner/aapt2 checks."
    exit 0
}

$apksigner = Join-Path $buildToolsDir "apksigner.bat"
if (-not (Test-Path $apksigner)) { $apksigner = Join-Path $buildToolsDir "apksigner" }
$aapt2 = Join-Path $buildToolsDir "aapt2.exe"
if (-not (Test-Path $aapt2)) { $aapt2 = Join-Path $buildToolsDir "aapt2" }

Write-Host "Verifying APK signing with apksigner..." -ForegroundColor Yellow
& $apksigner verify --verbose --print-certs $publicApkPath
if ($LASTEXITCODE -ne 0) {
    throw "apksigner verification failed!"
}

if (Test-Path $aapt2) {
    Write-Host "Verifying APK metadata with aapt2..." -ForegroundColor Yellow
    $badging = & $aapt2 dump badging $publicApkPath | Select-Object -First 3
    $badging | ForEach-Object { Write-Host "  $_" -ForegroundColor Gray }
    $headerLine = ($badging | Select-Object -First 1)
    if ($headerLine -notmatch "versionCode='$newVersionCode'") {
        throw "aapt2 versionCode mismatch! Expected $newVersionCode, got: $headerLine"
    }
}

Write-Host ""
Write-Host "OTA Release v$newVersionName ($newVersionCode) ready!" -ForegroundColor Cyan
Write-Host "Next: git add public/apk apk pubspec.yaml && git commit -m `"OTA v$newVersionName ($newVersionCode)`" && git push" -ForegroundColor Cyan
