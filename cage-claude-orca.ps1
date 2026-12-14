<#
.SYNOPSIS
    Orca-dedicated launcher wrapper for running Cage's Claude from local Windows terminals.

.DESCRIPTION
    - Reports Cage Claude quota to Orca's native /statusline/claude endpoint at session start & exit.
    - Strips ORCA_AGENT_HOOK_* internal auth variables before spawning Cage.
    - Delegates to $env:CAGE_CLAUDE_WRAPPER if set, otherwise invokes `cage.exe claude` directly
      while preserving stdin/stdout/stderr, arguments, and exit code.
#>

$adapterDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$reporter = Join-Path $adapterDir 'report-cage-usage.ps1'

if (Test-Path -LiteralPath $reporter) {
    Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $reporter
    ) -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
}

# Temporarily strip Orca internal hook auth variables before launching Cage.
$savedVars = @{}
$stripNames = @(
    'ORCA_AGENT_HOOK_TOKEN',
    'ORCA_AGENT_HOOK_ENDPOINT',
    'ORCA_AGENT_HOOK_CURL_CONFIG',
    'ORCA_AGENT_HOOK_PORT',
    'CAGE_CLAUDE_DEBUG'
)
foreach ($name in $stripNames) {
    $savedVars[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}
foreach ($name in $stripNames) {
    if ($name -ne 'CAGE_CLAUDE_DEBUG') {
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
}
$env:CAGE_CLAUDE_DEBUG = '0'

$exitCode = 0
try {
    if ($env:CAGE_CLAUDE_WRAPPER -and (Test-Path -LiteralPath $env:CAGE_CLAUDE_WRAPPER)) {
        & $env:CAGE_CLAUDE_WRAPPER @args
        $exitCode = $LASTEXITCODE
    } else {
        $cageExe = if ($env:CAGE_EXE_PATH -and (Test-Path -LiteralPath $env:CAGE_EXE_PATH)) {
            $env:CAGE_EXE_PATH
        } else {
            (Get-Command cage.exe -ErrorAction Stop).Source
        }
        $subcmd = if ($env:CAGE_CLAUDE_ACCOUNT) { $env:CAGE_CLAUDE_ACCOUNT } else { 'claude' }
        & $cageExe $subcmd @args
        $exitCode = $LASTEXITCODE
    }
} finally {
    foreach ($name in $stripNames) {
        [Environment]::SetEnvironmentVariable($name, $savedVars[$name], 'Process')
    }
}

if (Test-Path -LiteralPath $reporter) {
    Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $reporter
    ) -WindowStyle Hidden -ErrorAction SilentlyContinue | Out-Null
}

exit $exitCode
