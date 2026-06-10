param(
  [ValidateSet('web', 'android', 'apk-debug', 'debug', 'apk-local', 'release-local', 'release', 'android-embedded', 'apk-debug-embedded', 'release-embedded', 'proxy', 'prepare-android', 'stop', 'test-ai')]
  [string]$Mode = 'web',
  [string]$Device = '',
  [int]$Port = 8787,
  [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot)
)

$ErrorActionPreference = 'Stop'

function Write-Step([string]$Message) {
  Write-Host "[StarTrack AI] $Message"
}

function Get-OpenAiKeyFromText([string]$Raw) {
  if ([string]::IsNullOrWhiteSpace($Raw)) {
    return ''
  }

  $assigned = [regex]::Match($Raw, "(?m)^\s*OPENAI_API_KEY\s*=\s*(.+?)\s*$")
  if ($assigned.Success) {
    $value = $assigned.Groups[1].Value.Trim().Trim('"').Trim("'")
    if ($value.StartsWith('sk-')) {
      return $value
    }
  }

  $loose = [regex]::Match($Raw, "\bsk-[A-Za-z0-9_-]{20,}\b")
  if ($loose.Success) {
    return $loose.Value
  }

  return ''
}

function Get-EmbeddedOpenAiKey {
  $fromEnv = Get-OpenAiKeyFromText $env:OPENAI_API_KEY
  if (-not [string]::IsNullOrWhiteSpace($fromEnv)) {
    return $fromEnv
  }

  $apiKeyPath = Join-Path $ProjectRoot 'Open API.txt'
  if (Test-Path $apiKeyPath) {
    $fromFile = Get-OpenAiKeyFromText (Get-Content $apiKeyPath -Raw)
    if (-not [string]::IsNullOrWhiteSpace($fromFile)) {
      return $fromFile
    }
  }

  throw "No OpenAI API key found. Set OPENAI_API_KEY or put it in Open API.txt."
}

function Get-ProxyBaseUrl {
  return "http://127.0.0.1:$Port"
}

function Get-ProxyHealthUrl {
  return "$(Get-ProxyBaseUrl)/health"
}

function Test-ProxyReady {
  try {
    $response = Invoke-RestMethod -Method Get -Uri (Get-ProxyHealthUrl) -TimeoutSec 2
    return [bool]$response.ok
  } catch {
    return $false
  }
}

function Get-ProxyProcessIds {
  $rows = netstat -ano | Select-String ":$Port"
  $processIds = @()
  foreach ($row in $rows) {
    $text = $row.ToString()
    if ($text -match '\sLISTENING\s+(\d+)\s*$') {
      $processIds += [int]$Matches[1]
    }
  }
  return $processIds | Select-Object -Unique
}

function Start-ProxyIfNeeded {
  if (Test-ProxyReady) {
    Write-Step "Local AI proxy already running at $(Get-ProxyBaseUrl)"
    return
  }

  $staleProcessIds = @(Get-ProxyProcessIds)
  if ($staleProcessIds.Count -gt 0) {
    Write-Step "Port $Port is busy but not serving the current AI proxy. Restarting it..."
    foreach ($processId in $staleProcessIds) {
      Stop-Process -Id $processId -Force
    }
    Start-Sleep -Milliseconds 500
  }

  $scriptPath = Join-Path $ProjectRoot 'scripts\start_local_openai_proxy.ps1'
  if (-not (Test-Path $scriptPath)) {
    throw "Proxy starter not found: $scriptPath"
  }

  Write-Step "Starting local AI proxy in the background..."
  Start-Process `
    -FilePath 'powershell.exe' `
    -ArgumentList @(
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-File',
      $scriptPath,
      '-Port',
      $Port,
      '-ProjectRoot',
      $ProjectRoot
    ) `
    -WindowStyle Hidden | Out-Null

  for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    if (Test-ProxyReady) {
      Write-Step "Local AI proxy ready at $(Get-ProxyBaseUrl)"
      return
    }
  }

  throw "Local AI proxy did not become ready. Run scripts\start_local_openai_proxy.ps1 once to see the error."
}

function Stop-Proxy {
  $processIds = @(Get-ProxyProcessIds)
  if ($processIds.Count -eq 0) {
    Write-Step "No local AI proxy found on port $Port."
    return
  }

  foreach ($processId in $processIds) {
    Stop-Process -Id $processId -Force
  }
  Write-Step "Stopped local AI proxy on port $Port."
}

function Get-AdbPath {
  $command = Get-Command adb -ErrorAction SilentlyContinue
  if ($command) {
    return $command.Source
  }

  $sdkRoots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT) |
    Where-Object { -not [string]::IsNullOrWhiteSpace($_) }

  foreach ($root in $sdkRoots) {
    $candidate = Join-Path $root 'platform-tools\adb.exe'
    if (Test-Path $candidate) {
      return $candidate
    }
  }

  $defaultCandidate = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe'
  if (Test-Path $defaultCandidate) {
    return $defaultCandidate
  }

  return ''
}

function Enable-AndroidReverse {
  $adb = Get-AdbPath
  if ([string]::IsNullOrWhiteSpace($adb)) {
    Write-Step "adb not found. Android will use Flutter defaults; install Android platform-tools for network-proof localhost AI."
    return
  }

  $rawDevices = & $adb devices | Select-Object -Skip 1
  $deviceIds = @()
  foreach ($line in $rawDevices) {
    if ($line -match '^([^\s]+)\s+device$') {
      $deviceIds += $Matches[1]
    }
  }

  if ($Device -and $Device -ne 'android') {
    $deviceIds = @($Device)
  }

  if ($deviceIds.Count -eq 0) {
    Write-Step "No adb device is online yet. Debug APKs still use local proxy URL; run prepare-android after connecting a device."
    return
  }

  foreach ($deviceId in $deviceIds) {
    & $adb -s $deviceId reverse "tcp:$Port" "tcp:$Port" | Out-Null
    Write-Step "ADB reverse enabled for ${deviceId}: device localhost:$Port -> PC localhost:$Port"
  }
}

function Invoke-Flutter([string[]]$FlutterArgs) {
  Set-Location $ProjectRoot
  & flutter @FlutterArgs
}

function Invoke-ProxyPost([string]$Path, [hashtable]$Payload) {
  $json = $Payload | ConvertTo-Json -Depth 12
  return Invoke-RestMethod -Method Post -Uri "$(Get-ProxyBaseUrl)/$Path" -ContentType 'application/json' -Body $json -TimeoutSec 120
}

function Invoke-ProxyPostSafe([string]$Path, [hashtable]$Payload) {
  try {
    return @{ ok = $true; data = (Invoke-ProxyPost $Path $Payload) }
  } catch {
    $status = if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode } else { -1 }
    $details = if ($_.ErrorDetails -and $_.ErrorDetails.Message) {
      $_.ErrorDetails.Message
    } else {
      $_.Exception.Message
    }
    return @{ ok = $false; status = $status; details = $details }
  }
}

function Test-AiEndpoints {
  Start-ProxyIfNeeded
  $health = Invoke-RestMethod -Method Get -Uri (Get-ProxyHealthUrl) -TimeoutSec 8
  Write-Step "health ok=$($health.ok)"

  $rerank = Invoke-ProxyPostSafe 'openAiRerank' @{
    userProfile = @{ role = 'student'; skills = @('flutter', 'firebase') }
    posts = @(
      @{ id = 'p1'; title = 'Flutter Firebase app'; skills = @('flutter', 'firebase'); type = 'project' },
      @{ id = 'p2'; title = 'Agriculture report'; skills = @('agriculture'); type = 'project' }
    )
  }
  if ($rerank.ok) {
    Write-Step "openAiRerank rows=$($rerank.data.ranking.Count)"
  } else {
    Write-Step "openAiRerank failed status=$($rerank.status) details=$($rerank.details)"
  }

  $skills = Invoke-ProxyPostSafe 'openAiSkillPatterns' @{
    skills = @('flutter', 'firebase', 'react', 'python', 'machine learning')
    mode = 'local-test'
    maxClusters = 4
  }
  if ($skills.ok) {
    Write-Step "openAiSkillPatterns clusters=$($skills.data.clusters.Count)"
  } else {
    Write-Step "openAiSkillPatterns failed status=$($skills.status) details=$($skills.details)"
  }

  $chatbot = Invoke-ProxyPostSafe 'openAiChatbot' @{
    prompt = 'Return JSON {"answer": string}. Answer briefly: what is MUST StarTrack?'
  }
  if ($chatbot.ok) {
    Write-Step "openAiChatbot contentChars=$($chatbot.data.content.Length)"
  } else {
    Write-Step "openAiChatbot failed status=$($chatbot.status) details=$($chatbot.details)"
  }

  $validation = Invoke-ProxyPostSafe 'openAiProjectValidation' @{
    post = @{
      id = 'local-test-project'
      type = 'project'
      title = 'Solar powered irrigation monitor'
      description = 'A student prototype using sensors to track soil moisture and control irrigation for a campus farm.'
      faculty = 'Faculty of Computing and Informatics'
      skillsUsed = @('iot', 'firebase', 'sensors')
      mediaUrls = @()
      externalLinks = @(@{ url = 'https://github.com/example/irrigation-monitor'; description = 'prototype repository' })
      ownershipAnswers = @{ role = 'I built the dashboard and sensor integration'; originality = 'Student prototype' }
      contentValidationAnswers = @{ academicPurpose = 'Applied IoT learning project'; methods = 'Prototype, sensor testing, and field observations' }
    }
  }
  if ($validation.ok) {
    Write-Step "openAiProjectValidation decision=$($validation.data.decision) confidence=$($validation.data.confidence)"
  } else {
    Write-Step "openAiProjectValidation failed status=$($validation.status) details=$($validation.details)"
  }
}

function Build-LocalReleaseApk {
  Start-ProxyIfNeeded
  Enable-AndroidReverse
  $flutterArgs = @('build', 'apk', '--release') + $commonDefines
  Invoke-Flutter $flutterArgs
  Write-Step 'Built a local-proxy release APK at build\app\outputs\flutter-apk\app-release.apk'
  Write-Step 'Keep USB debugging + adb reverse active while testing local AI on a physical Android device.'
}

function Get-EmbeddedDefines {
  $embeddedKey = Get-EmbeddedOpenAiKey
  Write-Step 'Embedded demo AI mode: bundling OpenAI key into the APK and using device internet directly.'
  Write-Step 'Use this only for the mini project/demo build; rotate the key before production.'
  return @(
    "--dart-define=OPENAI_API_KEY=$embeddedKey",
    "--dart-define=OPENAI_DISABLE_CLOUD_FALLBACK=false",
    "--dart-define=OPENAI_DISABLE_LOCAL_PROXY_FALLBACK=true",
    "--dart-define=OPENAI_CHATBOT_AI_ONLY=true"
  )
}

function Build-EmbeddedReleaseApk {
  $flutterArgs = @('build', 'apk', '--release') + (Get-EmbeddedDefines)
  Invoke-Flutter $flutterArgs
  Write-Step 'Built an embedded-demo-AI release APK at build\app\outputs\flutter-apk\app-release.apk'
  Write-Step 'This APK uses the phone internet directly for AI; no laptop proxy or USB reverse needed.'
}

$proxyBase = Get-ProxyBaseUrl
$commonDefines = @(
  "--dart-define=OPENAI_PROXY_BASE_URL=$proxyBase",
  "--dart-define=OPENAI_PROXY_URL=$proxyBase/openAiRerank",
  "--dart-define=OPENAI_SKILL_PATTERN_PROXY_URL=$proxyBase/openAiSkillPatterns",
  "--dart-define=OPENAI_CHATBOT_PROXY_URL=$proxyBase/openAiChatbot",
  "--dart-define=OPENAI_PROJECT_VALIDATION_PROXY_URL=$proxyBase/openAiProjectValidation",
  "--dart-define=OPENAI_DISABLE_CLOUD_FALLBACK=true",
  "--dart-define=OPENAI_CHATBOT_AI_ONLY=true"
)
Write-Step 'Default modes use the local AI proxy with no OpenAI key in the app; embedded modes bundle the key for demo-only APKs.'

switch ($Mode) {
  'proxy' {
    Start-ProxyIfNeeded
    Write-Step "Proxy only mode. AI endpoints are under $proxyBase"
  }
  'prepare-android' {
    Start-ProxyIfNeeded
    Enable-AndroidReverse
    Write-Step "Android AI is prepared. Use proxy base $proxyBase in Flutter defines."
  }
  'stop' {
    Stop-Proxy
  }
  'test-ai' {
    Test-AiEndpoints
  }
  'web' {
    Start-ProxyIfNeeded
    $flutterArgs = @('run', '-d', 'chrome') + $commonDefines
    Invoke-Flutter $flutterArgs
  }
  'android' {
    Start-ProxyIfNeeded
    Enable-AndroidReverse
    $targetDevice = if ([string]::IsNullOrWhiteSpace($Device)) { 'android' } else { $Device }
    $flutterArgs = @('run', '-d', $targetDevice) + $commonDefines
    Invoke-Flutter $flutterArgs
  }
  'apk-debug' {
    Start-ProxyIfNeeded
    Enable-AndroidReverse
    $flutterArgs = @('build', 'apk', '--debug') + $commonDefines
    Invoke-Flutter $flutterArgs
    Write-Step "Built a local-proxy debug APK at build\app\outputs\flutter-apk\app-debug.apk"
  }
  'debug' {
    Start-ProxyIfNeeded
    Enable-AndroidReverse
    $flutterArgs = @('build', 'apk', '--debug') + $commonDefines
    Invoke-Flutter $flutterArgs
    Write-Step "Built a local-proxy debug APK at build\app\outputs\flutter-apk\app-debug.apk"
  }
  'apk-local' {
    Build-LocalReleaseApk
  }
  'release-local' {
    Build-LocalReleaseApk
  }
  'release' {
    Build-LocalReleaseApk
  }
  'android-embedded' {
    $targetDevice = if ([string]::IsNullOrWhiteSpace($Device)) { 'android' } else { $Device }
    $flutterArgs = @('run', '-d', $targetDevice) + (Get-EmbeddedDefines)
    Invoke-Flutter $flutterArgs
  }
  'apk-debug-embedded' {
    $flutterArgs = @('build', 'apk', '--debug') + (Get-EmbeddedDefines)
    Invoke-Flutter $flutterArgs
    Write-Step "Built an embedded-demo-AI debug APK at build\app\outputs\flutter-apk\app-debug.apk"
  }
  'release-embedded' {
    Build-EmbeddedReleaseApk
  }
}
