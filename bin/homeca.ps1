#!/usr/bin/env pwsh
# HomeCA Main Entrypoint (PowerShell CLI & Interactive TUI Dispatcher)
$ErrorActionPreference = "Stop"

$LibDir = Join-Path (Split-Path -Parent $PSScriptRoot) "lib/ps1"
. (Join-Path $LibDir "Common.ps1")
. (Join-Path $LibDir "Config.ps1")
if (Test-Path (Join-Path $LibDir "Hardware.ps1")) { . (Join-Path $LibDir "Hardware.ps1") }
. (Join-Path $LibDir "Root.ps1")
. (Join-Path $LibDir "Intermediate.ps1")
if (Test-Path (Join-Path $LibDir "Cert.ps1"))  { . (Join-Path $LibDir "Cert.ps1") }
if (Test-Path (Join-Path $LibDir "Renew.ps1")) { . (Join-Path $LibDir "Renew.ps1") }
if (Test-Path (Join-Path $LibDir "Trust.ps1")) { . (Join-Path $LibDir "Trust.ps1") }
if (Test-Path (Join-Path $LibDir "Ui.ps1"))    { . (Join-Path $LibDir "Ui.ps1") }

$filteredArgs = @()
$launchTui = $false

for ($i = 0; $i -lt $args.Count; $i++) {
    switch ($args[$i]) {
        "--dir"             { $env:HOMECA_DIR = $args[++$i] }
        "--non-interactive" { $env:HOMECA_NON_INTERACTIVE = "1" }
        "--no-gum"          { $env:HOMECA_NO_GUM = "1" }
        "--passphrase-file" { $env:HOMECA_PASSPHRASE_FILE = $args[++$i] }
        "--json"            { $env:HOMECA_OUTPUT_JSON = "1" }
        "--tui"             { $launchTui = $true }
        "-h"                { Write-Output "Usage: homeca.ps1 [global-options] <command> [subcommand] [flags]"; exit 0 }
        "--help"            { Write-Output "Usage: homeca.ps1 [global-options] <command> [subcommand] [flags]"; exit 0 }
        default             { $filteredArgs += $args[$i] }
    }
}

if ($launchTui -or $filteredArgs.Count -eq 0) {
    if (Get-Command Start-HomeCaTui -ErrorAction SilentlyContinue) {
        Start-HomeCaTui
        exit 0
    }
    Write-Output "Usage: homeca.ps1 [global-options] <command> [subcommand] [flags]"
    exit 0
}

$cmd = $filteredArgs[0]
$sub = if ($filteredArgs.Count -gt 1) { $filteredArgs[1] } else { "" }
$rest = if ($filteredArgs.Count -gt 2) { $filteredArgs[2..($filteredArgs.Count - 1)] } else { @() }

switch ($cmd) {
    { $_ -in @("tui", "ui") } {
        Start-HomeCaTui
    }
    "root" {
        switch ($sub) {
            "init"               { Initialize-HomeCaRoot -RemainingArgs $rest }
            "offload"            { Invoke-HomeCaRootOffload -RemainingArgs $rest }
            "restore"            { Restore-HomeCaRootKey -RemainingArgs $rest }
            "hardware-check"     { Test-HomeCaHardware -RemainingArgs $rest }
            "import-to-hardware" { Import-HomeCaRootToHardware -RemainingArgs $rest }
            "sign-intermediate"  { Sign-HomeCaIntermediateCsr -RemainingArgs $rest }
            "crl"                { Update-HomeCaRootCrl }
            default              { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown root subcommand '$sub'" }
        }
    }
    "intermediate" {
        switch ($sub) {
            "init"        { Initialize-HomeCaIntermediate -RemainingArgs $rest }
            "import-cert" { Import-HomeCaIntermediateCert -RemainingArgs $rest }
            "export"      { Export-HomeCaIntermediate -RemainingArgs $rest }
            "list"        { Get-HomeCaIntermediateList }
            default       { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown intermediate subcommand '$sub'" }
        }
    }
    "cert" {
        switch ($sub) {
            "create"       { New-HomeCaCertificate -RemainingArgs $rest }
            "export-chain" { Export-HomeCaCertificateChain -RemainingArgs $rest }
            "renew"        { Invoke-HomeCaCertificateRenewal -RemainingArgs $rest }
            "revoke"       { Revoke-HomeCaCertificate -RemainingArgs $rest }
            "list"         { Get-HomeCaRenewalStatus -RemainingArgs $rest }
            default        { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown cert subcommand '$sub'" }
        }
    }
    "renew" {
        switch ($sub) {
            "status" { Get-HomeCaRenewalStatus -RemainingArgs $rest }
            "list"   { Get-HomeCaRenewalStatus -RemainingArgs $rest }
            default  { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown renew subcommand '$sub'" }
        }
    }
    "trust" {
        switch ($sub) {
            "install-os"    { Invoke-HomeCaWithLock { Install-HomeCaWindowsTrust -RemainingArgs $rest } }
            "java-keystore" { Invoke-HomeCaWithLock { New-HomeCaJavaKeystore -RemainingArgs $rest } }
            "publish-ad"    { Invoke-HomeCaWithLock { Publish-HomeCaActiveDirectory -RemainingArgs $rest } }
            default         { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown trust subcommand '$sub'" }
        }
    }
    "serve" {
        $serveArgs = if ($filteredArgs.Count -gt 1) { $filteredArgs[1..($filteredArgs.Count - 1)] } else { @() }
        $repoRoot = Split-Path -Parent $PSScriptRoot
        $serverPy = Join-Path $repoRoot "lib/web/server.py"
        $homecaBin = Join-Path $repoRoot "bin/homeca"
        $ws = Get-HomeCaWorkspaceDir
        & python3 $serverPy --dir $ws --homeca-bin $homecaBin @serveArgs
        exit $LASTEXITCODE
    }
    default {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown command '$cmd'"
    }
}
