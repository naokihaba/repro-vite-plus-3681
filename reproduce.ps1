# Reproduce voidzero-dev/vite-plus#3681 on Windows.
#
# Exit codes:
#   0  Reproduced: `vp run --no-cache` blocks deletion of the task cache, and the control run deletes it.
#   2  Not reproduced: `vp run --no-cache` deleted the task cache.
#   1  Another failure occurred.

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not (Get-Command vp -ErrorAction SilentlyContinue)) {
    Write-Host 'error: vp is not on PATH. Install Vite+ first: irm https://vite.plus/ps1 | iex'
    exit 1
}

function Invoke-Vp {
    # Native stderr must not stop the script, so run through cmd.exe and merge the streams.
    $output = cmd.exe /d /c "vp $args 2>&1"
    [pscustomobject]@{ ExitCode = $LASTEXITCODE; Output = ($output -join "`n") }
}

Write-Host '=== versions ==='
Write-Host (Invoke-Vp --version).Output

Write-Host '=== trigger: vp run --no-cache clean-cache ==='
$trigger = Invoke-Vp run --no-cache clean-cache
Write-Host $trigger.Output
Write-Host "exit=$($trigger.ExitCode)"

Write-Host '=== control: vp node --run clean-cache ==='
$control = Invoke-Vp node --run clean-cache
Write-Host $control.Output
Write-Host "exit=$($control.ExitCode)"

Write-Host '=== result ==='
$triggerBlocked = $trigger.ExitCode -ne 0 -and $trigger.Output -match 'rmSync failed: EPERM'
$triggerDeleted = $trigger.ExitCode -eq 0 -and $trigger.Output -match 'rmSync: ok'
$controlDeleted = $control.ExitCode -eq 0 -and $control.Output -match 'rmSync: ok'

if ($triggerBlocked -and $controlDeleted) {
    Write-Host 'REPRODUCED: vp run --no-cache holds the task cache open, and the script cannot delete it.'
    exit 0
}
if ($triggerDeleted -and $controlDeleted) {
    Write-Host 'NOT REPRODUCED: the script deleted the task cache in both runs.'
    exit 2
}
Write-Host 'ERROR: unexpected result. Read the output above.'
exit 1
