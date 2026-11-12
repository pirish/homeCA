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

    # 6. Intermediate CA Issuer Bundle & Kubernetes cert-manager Manifest Export (Feature 002)
    $exportDir = Join-Path $env:HOMECA_DIR "export-k8s"
    & $Script:HomeCaPs1 --non-interactive intermediate export --name "int-ps-sub" --out-dir $exportDir --cert-manager --issuer-kind "ClusterIssuer"
    Assert-True (Test-Path (Join-Path $exportDir "intermediate.crt.pem")) "Exported intermediate.crt.pem via PowerShell"
    Assert-True (Test-Path (Join-Path $exportDir "intermediate.key.pem")) "Exported intermediate.key.pem via PowerShell"
    Assert-True (Test-Path (Join-Path $exportDir "fullchain.pem")) "Exported fullchain.pem via PowerShell"
    Assert-True (Test-Path (Join-Path $exportDir "cert-manager-issuer.yaml")) "Exported cert-manager-issuer.yaml via PowerShell"

    # 7. Offline Root CA Offload & Transient --offline-key Signing (Feature 002)
    $usbDir = Join-Path $env:HOMECA_DIR "usb-offline-root"
    & $Script:HomeCaPs1 --non-interactive root offload --to $usbDir
    Assert-True (-not (Test-Path (Join-Path $env:HOMECA_DIR "root/private/ca.key.pem"))) "Local Root CA private key removed after offload"
    Assert-True (Test-Path (Join-Path $usbDir "private/ca.key.pem")) "Offloaded Root CA private key exists on external storage"

    & $Script:HomeCaPs1 --non-interactive intermediate init --name "int-ps-offline" --cn "PS Offline Signed Int CA" --offline-key $usbDir --no-encrypt
    Assert-True (Test-Path (Join-Path $env:HOMECA_DIR "intermediates/int-ps-offline/certs/intermediate.crt.pem")) "Intermediate CA signed transiently via --offline-key"
    Assert-True (-not (Test-Path (Join-Path $env:HOMECA_DIR "root/private/ca.key.pem"))) "Zero local Root key residue after transient signing"

    # 8. OS Trust Anchor Install, Java Keystore & Active Directory Distribution (Feature 003)
    $debianRoot = Join-Path $env:HOMECA_DIR "debian-staging"
    New-Item -ItemType Directory -Force -Path (Join-Path $debianRoot "usr/local/share/ca-certificates") | Out-Null
    & $Script:HomeCaPs1 --non-interactive trust install-os --distro debian --target-root $debianRoot --no-update
    Assert-True (Test-Path (Join-Path $debianRoot "usr/local/share/ca-certificates/homeca-root.crt")) "Debian OS trust anchor installed via PowerShell"

    $javaTruststore = Join-Path $env:HOMECA_DIR "ps-truststore.p12"
    & $Script:HomeCaPs1 --non-interactive trust java-keystore --out $javaTruststore --storepass "changeit"
    Assert-True (Test-Path $javaTruststore) "Java PKCS#12 truststore generated via PowerShell"

    # 9. Web Application, REST API & Container Files (Feature 004)
    $repoRoot = Split-Path -Parent $PSScriptRoot
    Assert-True (Test-Path (Join-Path $repoRoot "lib/web/server.py")) "Python Web/API server module exists"
    Assert-True (Test-Path (Join-Path $repoRoot "Dockerfile")) "Dockerfile exists for container deployment"

    Complete-Tests
} finally {
    Remove-TestWorkspace
}
