<#
.SYNOPSIS
    Read-only bridge that reports Cage's active Claude quota (5-hour & 7-day windows)
    to Orca's native local /statusline/claude endpoint on Windows.

.DESCRIPTION
    - Reads only minimal quota fields from `cage agent call claude-accounts.get`
      (never reads, logs, or copies emails, OAuth tokens, or credential files).
    - Requires exactly one enabled & ready account to avoid multi-account mismatch.
    - Treats 0% as valid; omits missing or expired windows; skips stale caches.
    - Uses only Orca's normal local hook context (ORCA_AGENT_HOOK_*).
#>
param(
    [string]$CageExe = '',
    [switch]$Refresh,
    [int]$MaxAgeMinutes = 20,
    [switch]$VerboseStatus
)

$ErrorActionPreference = 'Stop'

function Resolve-CageExe {
    param([string]$ExplicitPath)
    if ($ExplicitPath -and (Test-Path -LiteralPath $ExplicitPath)) { return $ExplicitPath }
    if ($env:CAGE_EXE_PATH -and (Test-Path -LiteralPath $env:CAGE_EXE_PATH)) { return $env:CAGE_EXE_PATH }
    $cmd = Get-Command cage.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Cage\resources\cage.exe'),
        'C:\Program Files\Cage\resources\cage.exe'
    )
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

# 1. Load Orca hook context normally provided to local Orca processes.
$hookEndpoint = $env:ORCA_AGENT_HOOK_ENDPOINT
$hookPort = $env:ORCA_AGENT_HOOK_PORT
$hookToken = $env:ORCA_AGENT_HOOK_TOKEN
$hookCurlCfg = $env:ORCA_AGENT_HOOK_CURL_CONFIG
$paneKey = if ($env:ORCA_PANE_KEY) { $env:ORCA_PANE_KEY } elseif ($env:ORCA_AGENT_PANE) { $env:ORCA_AGENT_PANE } else { '' }
$hookEnv = if ($env:ORCA_AGENT_HOOK_ENV) { $env:ORCA_AGENT_HOOK_ENV } else { 'production' }
$hookVersion = if ($env:ORCA_AGENT_HOOK_VERSION) { $env:ORCA_AGENT_HOOK_VERSION } else { '1' }

if ((!$hookPort -or !$hookToken) -and $hookEndpoint -and (Test-Path -LiteralPath $hookEndpoint)) {
    $lines = Get-Content -LiteralPath $hookEndpoint -ErrorAction SilentlyContinue
    foreach ($line in $lines) {
        if ($line -match '^\s*set\s+"?ORCA_AGENT_HOOK_PORT=([^"]+)"?\s*$') { $hookPort = $Matches[1].Trim() }
        elseif ($line -match '^\s*set\s+"?ORCA_AGENT_HOOK_TOKEN=([^"]+)"?\s*$') { $hookToken = $Matches[1].Trim() }
        elseif ($line -match '^\s*set\s+"?ORCA_AGENT_HOOK_CURL_CONFIG=([^"]+)"?\s*$') { $hookCurlCfg = $Matches[1].Trim() }
        elseif ($line -match '^\s*set\s+"?ORCA_AGENT_HOOK_ENV=([^"]+)"?\s*$') { $hookEnv = $Matches[1].Trim() }
        elseif ($line -match '^\s*set\s+"?ORCA_AGENT_HOOK_VERSION=([^"]+)"?\s*$') { $hookVersion = $Matches[1].Trim() }
    }
}

if (!$hookPort -or (!$hookToken -and !($hookCurlCfg -and (Test-Path -LiteralPath $hookCurlCfg)))) {
    if ($VerboseStatus) { Write-Output 'SKIP: Orca hook context not available in this process.' }
    exit 0
}

# 2. Query Cage read-only (minimal quota fields only).
$resolvedCage = Resolve-CageExe -ExplicitPath $CageExe
if (!$resolvedCage) {
    if ($VerboseStatus) { Write-Output 'SKIP: cage.exe not found. Set CAGE_EXE_PATH or pass -CageExe.' }
    exit 0
}

$raw = & $resolvedCage agent call claude-accounts.get 2>$null
if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($raw)) {
    if ($VerboseStatus) { Write-Output 'SKIP: Cage query failed or Cage is offline.' }
    exit 0
}

try {
    $reply = $raw | ConvertFrom-Json
} catch {
    if ($VerboseStatus) { Write-Output 'SKIP: Cage response is not valid JSON.' }
    exit 0
}

if ($reply.status -ne 'completed' -or $null -eq $reply.data.accounts) {
    if ($VerboseStatus) { Write-Output 'SKIP: Cage accounts response incomplete.' }
    exit 0
}

$ready = @($reply.data.accounts | Where-Object { $_.enabled -eq $true -and $_.status -eq 'ready' })
if ($ready.Count -ne 1) {
    if ($VerboseStatus) { Write-Output ("SKIP: ReadyAccountCount=" + $ready.Count + " (must be 1).") }
    exit 0
}

$account = $ready[0]
$nowSec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$checkedAt = if ($account.usage_checked_at) { [long]$account.usage_checked_at } else { 0 }
$ageSec = if ($checkedAt -gt 0) { $nowSec - $checkedAt } else { [long]::MaxValue }

if ($Refresh -and $account.id) {
    $refreshJson = (@{ action = 'refresh'; id = [string]$account.id } | ConvertTo-Json -Compress)
    $rawRefreshed = $refreshJson | & $resolvedCage agent call claude-accounts.change --input - --wait 30s 2>$null
    if ($LASTEXITCODE -eq 0 -and ![string]::IsNullOrWhiteSpace($rawRefreshed)) {
        try {
            $reply2 = $rawRefreshed | ConvertFrom-Json
            if ($reply2.status -eq 'completed' -and $null -ne $reply2.data.accounts) {
                $ready2 = @($reply2.data.accounts | Where-Object { $_.enabled -eq $true -and $_.status -eq 'ready' })
                if ($ready2.Count -eq 1) {
                    $account = $ready2[0]
                    $nowSec = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
                    $checkedAt = if ($account.usage_checked_at) { [long]$account.usage_checked_at } else { 0 }
                    $ageSec = if ($checkedAt -gt 0) { $nowSec - $checkedAt } else { [long]::MaxValue }
                }
            }
        } catch { }
    }
}

if ($account.usage_status -ne 'reported') {
    if ($VerboseStatus) { Write-Output ('SKIP: usage_status=' + $account.usage_status) }
    exit 0
}

if ($ageSec -gt ($MaxAgeMinutes * 60)) {
    if ($VerboseStatus) { Write-Output ("SKIP: Cage cache is stale (age=" + [math]::Round($ageSec / 60, 1) + " min > " + $MaxAgeMinutes + " min).") }
    exit 0
}

# Build rate_limits payload (0% is valid; missing or expired windows are omitted).
$rateLimits = @{}
foreach ($key in 'five_hour', 'seven_day') {
    $w = $account.quota.$key
    if ($null -eq $w -or $null -eq $w.used_percentage) { continue }
    $pct = [double]$w.used_percentage
    if ([double]::IsNaN($pct) -or [double]::IsInfinity($pct) -or $pct -lt 0 -or $pct -gt 100) { continue }
    $resetSec = if ($w.resets_at) { [long]$w.resets_at } else { 0 }
    if ($resetSec -le $nowSec) { continue }
    $rateLimits[$key] = @{
        used_percentage = $pct
        resets_at = $resetSec
    }
}

if ($rateLimits.Count -eq 0) {
    if ($VerboseStatus) { Write-Output 'SKIP: No non-expired quota windows available.' }
    exit 0
}

$payloadObj = @{
    session_id = 'cage-local-' + ([string]$account.id)
    rate_limits = $rateLimits
}
$payloadJson = $payloadObj | ConvertTo-Json -Depth 5 -Compress

# Match Orca's official claude-statusline.cmd contract: empty configDir when CLAUDE_CONFIG_DIR is unset.
$configDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { '' }

# 3. POST to Orca local /statusline/claude endpoint.
$tmpPayload = Join-Path $env:TEMP ("orca-cage-statusline-" + [Guid]::NewGuid().ToString('N') + ".json")
try {
    [System.IO.File]::WriteAllText($tmpPayload, $payloadJson, (New-Object System.Text.UTF8Encoding($false)))
    $curlExe = Join-Path $env:SystemRoot 'System32\curl.exe'
    $curlArgs = @(
        '-sS', '-o', 'NUL', '-w', '%{http_code}',
        '-X', 'POST',
        "http://127.0.0.1:$hookPort/statusline/claude",
        '--connect-timeout', '1',
        '--max-time', '2',
        '--noproxy', '127.0.0.1',
        '-H', 'Content-Type: application/x-www-form-urlencoded'
    )
    if ($hookCurlCfg -and (Test-Path -LiteralPath $hookCurlCfg)) {
        $curlArgs += @('-K', $hookCurlCfg)
    } else {
        $curlArgs += @('-H', "X-Orca-Agent-Hook-Token: $hookToken")
    }
    $curlArgs += @(
        '--data-urlencode', "paneKey=$paneKey",
        '--data-urlencode', "configDir=$configDir",
        '--data-urlencode', "env=$hookEnv",
        '--data-urlencode', "version=$hookVersion",
        '--data-urlencode', "payload@$tmpPayload"
    )
    $httpCode = & $curlExe @curlArgs 2>$null
    if ($VerboseStatus) {
        $fh = if ($rateLimits.ContainsKey('five_hour')) { "$($rateLimits['five_hour'].used_percentage)%" } else { 'N/A' }
        $sd = if ($rateLimits.ContainsKey('seven_day')) { "$($rateLimits['seven_day'].used_percentage)%" } else { 'N/A' }
        Write-Output "REPORTED: HTTP=$httpCode five_hour=$fh seven_day=$sd checked_age_min=$([math]::Round($ageSec / 60, 1))"
    }
} finally {
    Remove-Item -LiteralPath $tmpPayload -Force -ErrorAction SilentlyContinue
}
