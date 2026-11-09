#!/usr/bin/env pwsh
# Automated test runner for HomeCA PowerShell implementation
$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "Test-Helpers.ps1")

Write-Host "========================================"
Write-Host "Running HomeCA PowerShell Test Suite"
Write-Host "========================================"

Initialize-TestWorkspace
try {
    # 1. Root CA Init
    & $Script:HomeCaPs1 --non-interactive root init --cn "PS Root CA" --org "HomeCA PS" --country "US" --no-encrypt
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "root/certs/ca.crt.pem")) "Root CA certificate created via PowerShell"
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "audit.jsonl")) "Audit log created via PowerShell"

    # 2. Parallel & Series Intermediate CAs
    & $Script:HomeCaPs1 --non-interactive intermediate init --name "int-ps-parent" --cn "PS Parent Int CA" --parent "root" --pathlen 1 --no-encrypt
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "intermediates/int-ps-parent/certs/intermediate.crt.pem")) "Parent Intermediate CA created"

    & $Script:HomeCaPs1 --non-interactive intermediate init --name "int-ps-sub" --cn "PS Sub Int CA" --parent "int-ps-parent" --pathlen 0 --no-encrypt
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "intermediates/int-ps-sub/certs/chain.pem")) "Series Subordinate Intermediate CA and chain created"

    # 3. Leaf Certificate Issuance with Full-Chain & PKCS#12 Export
    & $Script:HomeCaPs1 --non-interactive cert create --ca "int-ps-sub" --name "app.home.arpa" --cn "app.home.arpa" --san "DNS:app.home.arpa,IP:10.0.0.10" --profile "server" --days 30 --full-chain --include-root --pkcs12 --pkcs12-pass ""
    $leafCert = Join-Path $env:HOMECA_DIR "intermediates/int-ps-sub/issued/app.home.arpa/certs/app.home.arpa.crt.pem"
    $fullChain = Join-Path $env:HOMECA_DIR "intermediates/int-ps-sub/issued/app.home.arpa/certs/app.home.arpa.fullchain.pem"
    $p12File = Join-Path $env:HOMECA_DIR "intermediates/int-ps-sub/issued/app.home.arpa/certs/app.home.arpa.p12"
    Assert-True (Test-Path $leafCert) "Leaf certificate issued via PowerShell"
    Assert-True (Test-Path $fullChain) "Full-chain bundle exported via PowerShell"
    Assert-True (Test-Path $p12File) "PKCS#12 bundle exported via PowerShell"

    # 4. Renewal Status & Single-Step Certificate Renewal
    $statusJson = & $Script:HomeCaPs1 --json renew status --expiring-within 45 | ConvertFrom-Json
    Assert-Equal "ExpiringSoon" $statusJson[0].effective_status "Certificate within 45-day threshold flagged as ExpiringSoon"

    & $Script:HomeCaPs1 --non-interactive cert renew --ca "int-ps-sub" --name "app.home.arpa" --full-chain
    $inv = Get-Content (Join-Path $env:HOMECA_DIR "inventory.json") -Raw | ConvertFrom-Json
    Assert-Equal 2 $inv.items.Count "Inventory contains original and renewed certificate records"

    # 5. Revocation & CRL
    & $Script:HomeCaPs1 --non-interactive cert revoke --ca "int-ps-sub" --name "app.home.arpa" --reason "superseded"
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "intermediates/int-ps-sub/crl/intermediate.crl.pem")) "Intermediate CRL generated upon revocation"

    Complete-Tests
} finally {
    Remove-TestWorkspace
}
