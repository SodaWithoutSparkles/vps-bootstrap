<#
.SYNOPSIS
    Uploads and executes vps-setup.sh on a remote Debian/Ubuntu VPS over SSH.

.EXAMPLE
    .\deploy-vps.ps1 -TargetHost 203.0.113.10 -KeyPath C:\Users\user\.ssh\id_ed25519

.EXAMPLE
    .\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf -NonInteractive
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$TargetHost,

    [string]$User = "",

    [int]$Port = 0,

    [string]$KeyPath = "",

    [string]$Config = "",

    [switch]$NonInteractive,

    [switch]$DryRun,

    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SetupScript = Join-Path $ScriptDir "vps-setup.sh"
if (-not (Test-Path $SetupScript)) {
    throw "Cannot find vps-setup.sh at $SetupScript"
}

$Target = if ($TargetHost -match "@" -or $User -eq "") { $TargetHost } else { "$User@$TargetHost" }

$SshOpts = @()
$ScpOpts = @()
if ($Port -gt 0) {
    $SshOpts += @("-p", $Port.ToString())
    $ScpOpts += @("-P", $Port.ToString())
}
if ($KeyPath -ne "") {
    if (-not (Test-Path $KeyPath)) {
        throw "SSH key not found: $KeyPath"
    }
    $SshOpts += @("-i", $KeyPath)
    $ScpOpts += @("-i", $KeyPath)
}

function Convert-ToLfTempFile([string]$SourcePath) {
    $tempFile = [System.IO.Path]::GetTempFileName()
    $content = [System.IO.File]::ReadAllText($SourcePath) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($tempFile, $content, (New-Object System.Text.UTF8Encoding($false)))
    return $tempFile
}

$TempSetup = Convert-ToLfTempFile $SetupScript
$TempConfig = $null

try {
    Write-Host "Uploading vps-setup.sh to ${Target}:/tmp/vps-setup.sh ..." -ForegroundColor Cyan
    & scp @ScpOpts $TempSetup "${Target}:/tmp/vps-setup.sh"
    if ($LASTEXITCODE -ne 0) { throw "scp failed for vps-setup.sh" }

    $RemoteArgs = @()
    if ($Config -ne "") {
        if (-not (Test-Path $Config)) {
            throw "Config file not found: $Config"
        }
        $TempConfig = Convert-ToLfTempFile $Config
        Write-Host "Uploading config to ${Target}:/tmp/vps.conf ..." -ForegroundColor Cyan
        & scp @ScpOpts $TempConfig "${Target}:/tmp/vps.conf"
        if ($LASTEXITCODE -ne 0) { throw "scp failed for config file" }
        $RemoteArgs += @("--config", "/tmp/vps.conf")
    }

    if ($NonInteractive) { $RemoteArgs += "--non-interactive" }
    if ($DryRun) { $RemoteArgs += "--dry-run" }
    if ($ExtraArgs.Count -gt 0) { $RemoteArgs += $ExtraArgs }

    $ArgString = ($RemoteArgs | ForEach-Object { "'$($_ -replace "'", "'\''")'" }) -join " "
    $RemoteCmd = "if [ `"`$(id -u)`" -eq 0 ]; then bash /tmp/vps-setup.sh $ArgString; else sudo bash /tmp/vps-setup.sh $ArgString; fi; rc=`$?; rm -f /tmp/vps-setup.sh /tmp/vps.conf; exit `$rc"

    Write-Host "Running interactive setup on $Target ..." -ForegroundColor Cyan
    & ssh -t @SshOpts $Target $RemoteCmd
    exit $LASTEXITCODE
}
finally {
    Remove-Item -Force -ErrorAction SilentlyContinue $TempSetup
    if ($TempConfig) { Remove-Item -Force -ErrorAction SilentlyContinue $TempConfig }
}
