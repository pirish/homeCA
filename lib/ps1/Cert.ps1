# End-entity Leaf Certificate operations for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function New-HomeCaCertificate {
    param([string[]]$RemainingArgs)
    $caSlug = ""
    $name = ""
    $cn = ""
    $rawSans = @()
    $profile = "server"
    $days = 397
    $keyType = "ecdsa-p256"
    $fullChain = $false
    $includeRoot = $false
    $outDir = ""
    $pkcs12 = $false
    $pkcs12Pass = ""
    $noEncrypt = $true
    $force = $false
    $reuseKeyPath = ""
    $replacesSerial = $null

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--ca"                       { $caSlug = $RemainingArgs[++$i] }
            "--name"                     { $name = $RemainingArgs[++$i] }
            "--cn"                       { $cn = $RemainingArgs[++$i] }
            "--san"                      { $rawSans += $RemainingArgs[++$i] }
            "--profile"                  { $profile = $RemainingArgs[++$i] }
            "--days"                     { $days = [int]$RemainingArgs[++$i] }
            "--key-type"                 { $keyType = $RemainingArgs[++$i] }
            "--full-chain"               { $fullChain = $true }
            "--include-root"             { $includeRoot = $true }
            "--out-dir"                  { $outDir = $RemainingArgs[++$i] }
            "--pkcs12"                   { $pkcs12 = $true }
            "--pfx"                      { $pkcs12 = $true }
            "--pkcs12-pass"              { $pkcs12Pass = $RemainingArgs[++$i] }
            "--no-encrypt"               { $noEncrypt = $true }
            "--force"                    { $force = $true }
            "--internal-reuse-key"       { $reuseKeyPath = $RemainingArgs[++$i] }
            "--internal-replaces-serial" { $replacesSerial = $RemainingArgs[++$i] }
            default                      { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'cert create': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($caSlug) -or [string]::IsNullOrWhiteSpace($cn)) {
        if (Test-HomeCaNonInteractive) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --ca and --cn are required for 'cert create'"
        }
        if ([string]::IsNullOrWhiteSpace($caSlug)) { $caSlug = Read-Host "Issuing Intermediate CA Slug" }
        if ([string]::IsNullOrWhiteSpace($cn))     { $cn = Read-Host "Certificate Common Name (CN)" }
    }
    if ([string]::IsNullOrWhiteSpace($name)) { $name = $cn }

    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $intDir = Join-Path $ws "intermediates/$caSlug"
    $intMetaPath = Join-Path $intDir "ca-meta.json"
    if (-not (Test-Path $intMetaPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$caSlug' does not exist"
    }
    $intMeta = Get-Content $intMetaPath -Raw | ConvertFrom-Json
    if ($intMeta.status -ne "Active") {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$caSlug' is not Active"
    }

    $nowUtc = (Get-Date).ToUniversalTime()
    $intEndUtc = [DateTime]::Parse($intMeta.not_after).ToUniversalTime()
    if ($nowUtc.AddDays($days) -gt $intEndUtc.AddDays(1)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Requested validity ($days days) exceeds Intermediate CA '$caSlug' validity"
    }

    $sanJoined = ConvertTo-HomeCaNormalizedSans -RawSans ($rawSans -join ",") -DefaultCn $cn

    $certDir = Join-Path $intDir "issued/$name"
    if ((Test-Path $certDir) -and (-not $force) -and (-not $replacesSerial)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Certificate '$name' already exists under '$caSlug'"
    }

    New-Item -ItemType Directory -Path (Join-Path $certDir "certs"), (Join-Path $certDir "csr") -Force | Out-Null
    Protect-HomeCaDirectory -Path (Join-Path $certDir "private")

    $keyFile = Join-Path $certDir "private/$name.key.pem"
    $csrFile = Join-Path $certDir "csr/$name.csr.pem"
    $crtFile = Join-Path $certDir "certs/$name.crt.pem"
    $extFile = Join-Path $certDir "ext.cnf"

    if ($reuseKeyPath -and (Test-Path $reuseKeyPath)) {
        if ($reuseKeyPath -ne $keyFile) {
            Copy-Item -Path $reuseKeyPath -Destination $keyFile -Force
        }
        Protect-HomeCaKeyFile -Path $keyFile
    } else {
        New-HomeCaPrivateKey -KeyPath $keyFile -KeyType $keyType -NoEncrypt $noEncrypt
    }

    Write-HomeCaLeafExtConfig -ProfileName $profile -SanList $sanJoined -OutFile $extFile

    $subject = "/C=$($intMeta.country)/O=$($intMeta.org)/CN=$cn"
    & openssl req -config (Join-Path $intDir "openssl.cnf") -new -sha256 -key $keyFile -subj $subject -out $csrFile 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate CSR for '$name'"
    }

    $caArgs = @("ca", "-batch", "-config", (Join-Path $intDir "openssl.cnf"))
    if ($intMeta.no_encrypt -ne 1) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $caArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $caArgs += @("-extfile", $extFile, "-days", $days.ToString(), "-notext", "-md", "sha256", "-in", $csrFile, "-out", $crtFile)
    & openssl @caArgs 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to sign leaf certificate '$name'"
    }

    if ($fullChain -or $includeRoot -or $pkcs12 -or (-not [string]::IsNullOrWhiteSpace($outDir))) {
        $expArgs = @("--ca", $caSlug, "--name", $name)
        if ($includeRoot) { $expArgs += "--include-root" }
        if ($pkcs12)      { $expArgs += @("--pkcs12", "--pkcs12-pass", $pkcs12Pass) }
        if ($outDir)      { $expArgs += @("--out-dir", $outDir) }
        Export-HomeCaCertificateChain -RemainingArgs $expArgs -Quiet
    }

    $serial = Get-HomeCaCertSerial -CertPath $crtFile
    $notBefore = Get-HomeCaCertDateIso -CertPath $crtFile
    $notAfter = Get-HomeCaCertDateIso -CertPath $crtFile -EndDate
    $fcRel = if (Test-Path (Join-Path $certDir "certs/$name.fullchain.pem")) { "intermediates/$caSlug/issued/$name/certs/$name.fullchain.pem" } else { $null }
    $p12Rel = if (Test-Path (Join-Path $certDir "certs/$name.p12")) { "intermediates/$caSlug/issued/$name/certs/$name.p12" } else { $null }
    $sanArray = @($sanJoined -split ",\s*")

    $rec = [ordered]@{
        cert_id            = "$caSlug`:$serial"
        slug               = $name
        serial             = $serial
        ca_id              = $caSlug
        profile            = $profile
        subject            = $subject
        common_name        = $cn
        sans               = $sanArray
        key_type           = $keyType
        days               = $days
        not_before         = $notBefore
        not_after          = $notAfter
        status             = "Active"
        revoked_at         = $null
        revocation_reason  = $null
        replaces_serial    = $replacesSerial
        replaced_by_serial = $null
        cert_path          = "intermediates/$caSlug/issued/$name/certs/$name.crt.pem"
        key_path           = "intermediates/$caSlug/issued/$name/private/$name.key.pem"
        fullchain_path     = $fcRel
        pkcs12_path        = $p12Rel
    }
    ($rec | ConvertTo-Json -Depth 5) | Set-Content -Path (Join-Path $certDir "cert-meta.json") -Encoding UTF8

    $invPath = Join-Path $ws "inventory.json"
    $inv = Get-Content $invPath -Raw | ConvertFrom-Json
    $itemsList = @($inv.items)
    $itemsList += [PSCustomObject]$rec
    $inv.items = $itemsList
    ($inv | ConvertTo-Json -Depth 10) | Set-Content -Path $invPath -Encoding UTF8

    Write-HomeCaAuditLog -Action "cert.issue" -CaId $caSlug -Serial $serial -Subject $subject -Outcome "success" -Details "Issued $profile certificate '$name'"
    Write-HomeCaInfo "Issued certificate '$name' (serial: $serial) under '$caSlug'"
}

function Export-HomeCaCertificateChain {
    param([string[]]$RemainingArgs, [switch]$Quiet)
    $caSlug = ""
    $name = ""
    $includeRoot = $false
    $pkcs12 = $false
    $pkcs12Pass = ""
    $outDir = ""

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--ca"           { $caSlug = $RemainingArgs[++$i] }
            "--name"         { $name = $RemainingArgs[++$i] }
            "--include-root" { $includeRoot = $true }
            "--pkcs12"       { $pkcs12 = $true }
            "--pfx"          { $pkcs12 = $true }
            "--pkcs12-pass"  { $pkcs12Pass = $RemainingArgs[++$i] }
            "--out-dir"      { $outDir = $RemainingArgs[++$i] }
            default          { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'cert export-chain': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($caSlug) -or [string]::IsNullOrWhiteSpace($name)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --ca and --name are required"
    }

    $ws = Get-HomeCaWorkspaceDir
    $intDir = Join-Path $ws "intermediates/$caSlug"
    $certDir = Join-Path $intDir "issued/$name"
    $crtFile = Join-Path $certDir "certs/$name.crt.pem"
    $keyFile = Join-Path $certDir "private/$name.key.pem"
    $fcFile = Join-Path $certDir "certs/$name.fullchain.pem"
    $fcRootFile = Join-Path $certDir "certs/$name.fullchain-root.pem"
    $p12File = Join-Path $certDir "certs/$name.p12"

    if (-not (Test-Path $crtFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Certificate '$name' not found under '$caSlug'"
    }

    $leafContent = Get-Content $crtFile -Raw
    $intChainContent = Get-Content (Join-Path $intDir "certs/chain.pem") -Raw
    Set-Content -Path $fcFile -Value ($leafContent + $intChainContent) -Encoding UTF8 -NoNewline

    if ($includeRoot) {
        $rootChainContent = Get-Content (Join-Path $intDir "certs/root-chain.pem") -Raw
        Set-Content -Path $fcRootFile -Value ($leafContent + $rootChainContent) -Encoding UTF8 -NoNewline
    }

    if ($pkcs12) {
        & openssl pkcs12 -export -inkey $keyFile -in $crtFile -certfile (Join-Path $intDir "certs/root-chain.pem") -passout "pass:$pkcs12Pass" -out $p12File 2>$null
        if ($LASTEXITCODE -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to export PKCS#12 archive for '$name'"
        }
        Protect-HomeCaKeyFile -Path $p12File
    }

    if (-not [string]::IsNullOrWhiteSpace($outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
        Copy-Item -Path $crtFile, $keyFile, $fcFile -Destination $outDir -Force
        if (Test-Path $fcRootFile) { Copy-Item -Path $fcRootFile -Destination $outDir -Force }
        if (Test-Path $p12File)    { Copy-Item -Path $p12File -Destination $outDir -Force }
    }

    if (-not $Quiet) {
        $serial = Get-HomeCaCertSerial -CertPath $crtFile
        Write-HomeCaAuditLog -Action "cert.export-chain" -CaId $caSlug -Serial $serial -Subject $name -Outcome "success" -Details "Exported full chain for '$name'"
    }
}

function Revoke-HomeCaCertificate {
    param([string[]]$RemainingArgs)
    $caSlug = ""
    $name = ""
    $serial = ""
    $reason = "unspecified"

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--ca"     { $caSlug = $RemainingArgs[++$i] }
            "--name"   { $name = $RemainingArgs[++$i] }
            "--serial" { $serial = $RemainingArgs[++$i] }
            "--reason" { $reason = $RemainingArgs[++$i] }
            default    { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'cert revoke': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($caSlug) -or ([string]::IsNullOrWhiteSpace($name) -and [string]::IsNullOrWhiteSpace($serial))) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "--ca and (--name or --serial) are required"
    }

    $ws = Get-HomeCaWorkspaceDir
    $intDir = Join-Path $ws "intermediates/$caSlug"
    $invPath = Join-Path $ws "inventory.json"
    $inv = Get-Content $invPath -Raw | ConvertFrom-Json

    if ([string]::IsNullOrWhiteSpace($serial)) {
        $matching = @($inv.items | Where-Object { $_.ca_id -eq $caSlug -and $_.slug -eq $name -and $_.status -eq "Active" })
        if ($matching.Count -gt 0) {
            $serial = $matching[-1].serial
        }
    }

    $targetCrt = Join-Path $intDir "newcerts/$serial.pem"
    if (-not (Test-Path $targetCrt)) {
        $targetCrt = Join-Path $intDir "issued/$name/certs/$name.crt.pem"
    }
    if (-not (Test-Path $targetCrt)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Certificate not found for revocation"
    }

    $intMeta = Get-Content (Join-Path $intDir "ca-meta.json") -Raw | ConvertFrom-Json
    $caArgs = @("ca", "-batch", "-config", (Join-Path $intDir "openssl.cnf"))
    if ($intMeta.no_encrypt -ne 1) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $caArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    & openssl @caArgs -revoke $targetCrt -crl_reason $reason 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to revoke certificate $serial"
    }
    & openssl @caArgs -gencrl -out (Join-Path $intDir "crl/intermediate.crl.pem") 2>$null

    $revokedAt = Get-HomeCaUtcIso
    foreach ($item in $inv.items) {
        if ($item.cert_id -eq "$caSlug`:$serial") {
            $item.status = "Revoked"
            $item.revoked_at = $revokedAt
            $item.revocation_reason = $reason
        }
    }
    ($inv | ConvertTo-Json -Depth 10) | Set-Content -Path $invPath -Encoding UTF8
    Write-HomeCaAuditLog -Action "cert.revoke" -CaId $caSlug -Serial $serial -Subject $name -Outcome "success" -Details "Revoked certificate ($reason)"
}
