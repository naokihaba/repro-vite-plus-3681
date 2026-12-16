# Prepare a Windows guest for remote work from the host. Run in an elevated PowerShell.
# `winvm.sh bootstrap` serves this file with __PUBLIC_KEY__ and __VP_VERSION__ filled in.
# Each step is safe to run again.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$publicKey = '__PUBLIC_KEY__'
$vpVersion = '__VP_VERSION__'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { throw 'Run this script in an elevated PowerShell (Run as administrator).' }

Write-Host '[1/4] OpenSSH Server'
if (-not (Get-Service sshd -ErrorAction SilentlyContinue)) {
    # This step downloads the capability and can take 2 to 10 minutes.
    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null
}
Set-Service sshd -StartupType Automatic
Start-Service sshd
if (-not (Get-NetFirewallRule -Name sshd -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -Name sshd -DisplayName 'OpenSSH Server' -Protocol TCP -LocalPort 22 -Action Allow | Out-Null
}

Write-Host '[2/4] SSH public key'
function Add-KeyLine($path) {
    New-Item -Force -ItemType Directory (Split-Path $path) | Out-Null
    if (-not (Test-Path $path) -or -not (Select-String -Path $path -SimpleMatch $publicKey -Quiet)) {
        Add-Content -Path $path -Value $publicKey -Encoding ascii
    }
}
# sshd reads this file, not the profile file, for members of Administrators.
# It ignores the file unless only Administrators and SYSTEM can access it.
$adminKeys = Join-Path $env:ProgramData 'ssh\administrators_authorized_keys'
Add-KeyLine $adminKeys
icacls $adminKeys /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null
Add-KeyLine (Join-Path $env:USERPROFILE '.ssh\authorized_keys')

Write-Host '[3/4] Visual C++ runtime'
# vp.exe 1.9.0 exits with 0xC0000135 (STATUS_DLL_NOT_FOUND) without vcruntime140.dll.
if (-not (Test-Path "$env:SystemRoot\System32\vcruntime140.dll")) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    $installer = Join-Path $env:TEMP "vc_redist.$arch.exe"
    Invoke-WebRequest "https://aka.ms/vs/17/release/vc_redist.$arch.exe" -OutFile $installer -UseBasicParsing
    $process = Start-Process $installer -ArgumentList '/install', '/quiet', '/norestart' -Wait -PassThru
    # 3010 means that the installation succeeded and a restart is pending.
    if ($process.ExitCode -notin 0, 3010) { throw "vc_redist failed with exit code $($process.ExitCode)" }
}

Write-Host '[4/4] Vite+'
if ($vpVersion -eq 'skip') {
    Write-Host '  skipped'
} elseif (Get-Command vp -ErrorAction SilentlyContinue) {
    Write-Host '  vp is already installed; not changed'
} else {
    if ($vpVersion -ne 'latest') { $env:VP_VERSION = $vpVersion }
    Invoke-RestMethod https://vite.plus/ps1 | Invoke-Expression
}

Write-Host "Done. User: $(whoami)"
