param(
  [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
  [string]$OutputZip = '',
  [int]$MaxSizeMB = 700
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$Message) {
  Write-Host "[CD Package] $Message"
}

function Copy-IfExists([string]$Path, [string]$DestinationRoot) {
  $source = Join-Path $ProjectRoot $Path
  if (-not (Test-Path $source)) {
    return
  }

  $target = Join-Path $DestinationRoot $Path
  $targetDir = Split-Path -Parent $target
  New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
  Copy-Item -Path $source -Destination $target -Force
}

function Copy-Tree([string]$RelativePath, [string]$DestinationRoot) {
  $source = Join-Path $ProjectRoot $RelativePath
  if (-not (Test-Path $source)) {
    return
  }

  $target = Join-Path $DestinationRoot $RelativePath
  New-Item -ItemType Directory -Path $target -Force | Out-Null

  $excludeDirs = @(
    'build',
    '.dart_tool',
    '.idea',
    '.git',
    '.gradle',
    '.vscode',
    'node_modules',
    'Pods',
    'DerivedData',
    '.symlinks'
  )

  $excludeFiles = @(
    '*.iml',
    '*.log',
    '*.tmp',
    'local.properties',
    'serviceAccountKey.json'
  )

  $args = @(
    $source,
    $target,
    '*',
    '/E',
    '/R:1',
    '/W:1',
    '/NFL',
    '/NDL',
    '/NJH',
    '/NJS',
    '/NC',
    '/NS',
    '/NP',
    '/XD'
  ) + $excludeDirs + @('/XF') + $excludeFiles

  & robocopy @args | Out-Null
  $code = $LASTEXITCODE
  if ($code -gt 7) {
    throw "robocopy failed for $RelativePath (exit code: $code)"
  }
}

if ([string]::IsNullOrWhiteSpace($OutputZip)) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmm'
  $OutputZip = Join-Path $ProjectRoot "MUST_StarTrack_Important_Compilable_$stamp.zip"
}

$stagingRoot = Join-Path $env:TEMP ("must_startrack_cd_pkg_" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stagingRoot -Force | Out-Null

try {
  Write-Step "Preparing staging folder..."

  $rootFiles = @(
    'pubspec.yaml',
    'pubspec.lock',
    'analysis_options.yaml',
    'firebase.json',
    'firestore.rules',
    'firestore.indexes.json',
    'README.md',
    'AI_LOCAL_PROXY_COMMANDS.txt'
  )

  foreach ($file in $rootFiles) {
    Copy-IfExists -Path $file -DestinationRoot $stagingRoot
  }

  $folders = @(
    'lib',
    'assets',
    'android',
    'ios',
    'web',
    'windows',
    'linux',
    'macos',
    'test',
    'functions',
    'scripts'
  )

  foreach ($folder in $folders) {
    Write-Step "Including $folder"
    Copy-Tree -RelativePath $folder -DestinationRoot $stagingRoot
  }

  if (Test-Path $OutputZip) {
    Remove-Item $OutputZip -Force
  }

  Write-Step "Creating zip archive..."
  Compress-Archive -Path (Join-Path $stagingRoot '*') -DestinationPath $OutputZip -CompressionLevel Optimal

  $zipInfo = Get-Item $OutputZip
  $zipSizeMB = [math]::Round($zipInfo.Length / 1MB, 2)
  Write-Step "Archive created: $OutputZip"
  Write-Step "Archive size: $zipSizeMB MB"

  if ($zipSizeMB -gt $MaxSizeMB) {
    Write-Warning "Archive is larger than ${MaxSizeMB} MB. Remove extra documents/media or split across discs."
    exit 2
  }

  Write-Step "Archive is within ${MaxSizeMB} MB CD limit."
}
finally {
  if (Test-Path $stagingRoot) {
    Remove-Item $stagingRoot -Recurse -Force
  }
}
