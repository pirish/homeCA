# Shared assertions and workspace fixtures for HomeCA PowerShell tests
$ErrorActionPreference = "Stop"

$Script:RepoRoot = Split-Path -Parent $PSScriptRoot
$Script:HomeCaPs1 = Join-Path $Script:RepoRoot "bin/homeca.ps1"
$Script:TestCount = 0
$Script:FailCount = 0
$Script:TestTmpDir = $null

function Initialize-TestWorkspace {
    $baseTmp = if ($env:TEMP) { $env:TEMP } else { "/tmp" }
    $Script:TestTmpDir = Join-Path $baseTmp ("homeca-pstest-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Path $Script:TestTmpDir -Force | Out-Null
    $env:HOMECA_DIR = Join-Path $Script:TestTmpDir "ca-workspace"
    $env:HOMECA_NON_INTERACTIVE = "1"
    $env:HOMECA_NO_GUM = "1"
}

function Remove-TestWorkspace {
    if ($Script:TestTmpDir -and (Test-Path $Script:TestTmpDir)) {
        Remove-Item -Path $Script:TestTmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Assert-True {
    param([bool]$Condition, [string]$Message)
    $Script:TestCount++
    if ($Condition) {
        Write-Host "ok $($Script:TestCount) - $Message"
    } else {
        $Script:FailCount++
        Write-Host "not ok $($Script:TestCount) - $Message" -ForegroundColor Red
    }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message)
    $Script:TestCount++
    if ($Expected -eq $Actual) {
        Write-Host "ok $($Script:TestCount) - $Message"
    } else {
        $Script:FailCount++
        Write-Host "not ok $($Script:TestCount) - $Message (Expected '$Expected', Got '$Actual')" -ForegroundColor Red
    }
}

function Complete-Tests {
    Write-Host "1..$($Script:TestCount)"
    if ($Script:FailCount -gt 0) {
        throw "FAILED $($Script:FailCount) of $($Script:TestCount) PowerShell assertions"
    }
    Write-Host "# PASSED all $($Script:TestCount) PowerShell assertions"
}
