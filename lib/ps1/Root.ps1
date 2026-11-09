# Root CA lifecycle operations for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Initialize-HomeCaRoot {
    param([string[]]$RemainingArgs)
    $cn = ""
    $org = "HomeCA"
    $country = "US"
    $keyType = "ecdsa-p384"
    $days = 3650
    $noEncrypt = $false
    $force = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--cn"         { $cn = $RemainingArgs[++$i] }
            "--org"        { $org = $RemainingArgs[++$i] }
            "--country"    { $country = $RemainingArgs[++$i] }
            "--key-type"   { $keyType = $RemainingArgs[++$i] }
            "--days"       { $days = [int]$RemainingArgs[++$i] }
            "--no-encrypt" { $noEncrypt = $true }
            "--force"      { $force = $true }
            default        { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root init': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($cn)) {
        if (Test-HomeCaNonInteractive) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --cn for 'root init'"
        }
        $cn = Read-Host "Root CA Common Name (CN) [HomeCA Root Authority]"
        if ([string]::IsNullOrWhiteSpace($cn)) { $cn = "HomeCA Root Authority" }
    }

    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $crtFile = Join-Path $rootDir "certs/ca.crt.pem"

    if ((Test-Path $crtFile) -and (-not $force)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Root CA already exists at $rootDir. Use --force to overwrite."
    }
    if ($force -and (Test-Path $rootDir)) {
        Remove-Item -Path $rootDir -Recurse -Force
    }

    New-Item -ItemType Directory -Path (Join-Path $rootDir "certs"), (Join-Path $rootDir "crl"), (Join-Path $rootDir "newcerts") -Force | Out-Null
    Protect-HomeCaDirectory -Path (Join-Path $rootDir "private")
    Set-Content -Path (Join-Path $rootDir "index.txt") -Value "" -NoNewline
    Set-Content -Path (Join-Path $rootDir "serial") -Value "1000`n" -NoNewline
    Set-Content -Path (Join-Path $rootDir "crlnumber") -Value "1000`n" -NoNewline

    Write-HomeCaRootConfig -CaDir $rootDir -Cn $cn -Org $org -Country $country -DefaultDays $days -IntPathLen "0"

    $keyFile = Join-Path $rootDir "private/ca.key.pem"
    New-HomeCaPrivateKey -KeyPath $keyFile -KeyType $keyType -NoEncrypt $noEncrypt

    $reqArgs = @("req", "-config", (Join-Path $rootDir "openssl.cnf"), "-key", $keyFile)
    if (-not $noEncrypt) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $reqArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $reqArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $reqArgs += @("-new", "-x509", "-days", $days.ToString(), "-sha384", "-extensions", "v3_ca", "-out", $crtFile)
    & openssl @reqArgs 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate Root CA certificate"
    }

    $serial = Get-HomeCaCertSerial -CertPath $crtFile
    $notBefore = Get-HomeCaCertDateIso -CertPath $crtFile
    $notAfter = Get-HomeCaCertDateIso -CertPath $crtFile -EndDate
    $createdAt = Get-HomeCaUtcIso
    $subject = "/C=$country/O=$org/CN=$cn"

    $meta = [ordered]@{
        id          = "root"
        type        = "root"
        parent_type = "self"
        parent_id   = "root"
        subject     = $subject
        common_name = $cn
        org         = $org
        country     = $country
        key_type    = $keyType
        pathlen     = $null
        serial      = $serial
        not_before  = $notBefore
        not_after   = $notAfter
        no_encrypt  = if ($noEncrypt) { 1 } else { 0 }
        status      = "Active"
        created_at  = $createdAt
    }
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path (Join-Path $rootDir "ca-meta.json") -Encoding UTF8

    Write-HomeCaAuditLog -Action "root.init" -CaId "root" -Serial $serial -Subject $subject -Outcome "success" -Details "Initialized Root CA ($keyType, $days days)"
    Write-HomeCaInfo "Root CA initialized at $rootDir"
}

function Sign-HomeCaIntermediateCsr {
    param([string[]]$RemainingArgs)
    $csrFile = ""
    $outFile = ""
    $days = 1825
    $pathlen = "0"

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--csr"     { $csrFile = $RemainingArgs[++$i] }
            "--out"     { $outFile = $RemainingArgs[++$i] }
            "--days"    { $days = [int]$RemainingArgs[++$i] }
            "--pathlen" { $pathlen = $RemainingArgs[++$i] }
            default     { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root sign-intermediate': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($csrFile) -or [string]::IsNullOrWhiteSpace($outFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --csr and --out are required"
    }
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $keyFile = Join-Path $rootDir "private/ca.key.pem"
    if (-not (Test-Path $keyFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is offline (missing $keyFile)"
    }

    $rootMeta = Get-Content (Join-Path $rootDir "ca-meta.json") -Raw | ConvertFrom-Json
    $signCnf = Join-Path $rootDir "openssl.sign.cnf"
    Write-HomeCaRootConfig -CaDir $rootDir -Cn $rootMeta.common_name -Org $rootMeta.org -Country $rootMeta.country -DefaultDays $days -IntPathLen $pathlen -OutFile $signCnf

    $caArgs = @("ca", "-batch", "-config", $signCnf)
    if ($rootMeta.no_encrypt -ne 1) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $caArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $caArgs += @("-extensions", "v3_intermediate_ca", "-days", $days.ToString(), "-notext", "-md", "sha384", "-in", $csrFile, "-out", $outFile)
    & openssl @caArgs 2>$null
    $code = $LASTEXITCODE
    Remove-Item -Path $signCnf -Force -ErrorAction SilentlyContinue
    if ($code -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Root CA failed to sign Intermediate CSR"
    }

    $serial = Get-HomeCaCertSerial -CertPath $outFile
    Write-HomeCaAuditLog -Action "root.sign-intermediate" -CaId "root" -Serial $serial -Subject "Intermediate CSR" -Outcome "success" -Details "Signed Intermediate CSR (pathlen:$pathlen)"
}

function Update-HomeCaRootCrl {
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $keyFile = Join-Path $rootDir "private/ca.key.pem"
    if (-not (Test-Path $keyFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is offline"
    }
    $rootMeta = Get-Content (Join-Path $rootDir "ca-meta.json") -Raw | ConvertFrom-Json
    $caArgs = @("ca", "-config", (Join-Path $rootDir "openssl.cnf"))
    if ($rootMeta.no_encrypt -ne 1) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $caArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $caArgs += @("-gencrl", "-out", (Join-Path $rootDir "crl/ca.crl.pem"))
    & openssl @caArgs 2>$null
    Write-HomeCaAuditLog -Action "root.crl" -CaId "root" -Serial "CRL" -Subject "Root CA" -Outcome "success" -Details "Generated Root CA CRL"
}
