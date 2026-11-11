# Root CA lifecycle, offline storage, and hardware token operations for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Resolve-HomeCaOfflineKeyPath {
    param([string]$InputPath)
    if ([string]::IsNullOrWhiteSpace($InputPath)) { return $null }
    $cand = Join-Path $InputPath "private/ca.key.pem"
    if ((Test-Path $InputPath -PathType Container) -and (Test-Path $cand)) {
        return $cand
    }
    if (Test-Path $InputPath -PathType Leaf) {
        return $InputPath
    }
    return $null
}

function Initialize-HomeCaRoot {
    param([string[]]$RemainingArgs)
    $cn = ""
    $org = "HomeCA"
    $country = "US"
    $keyType = "ecdsa-p384"
    $days = 3650
    $noEncrypt = $false
    $hardware = ""
    $slot = "9c"
    $force = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--cn"         { $cn = $RemainingArgs[++$i] }
            "--org"        { $org = $RemainingArgs[++$i] }
            "--country"    { $country = $RemainingArgs[++$i] }
            "--key-type"   { $keyType = $RemainingArgs[++$i] }
            "--days"       { $days = [int]$RemainingArgs[++$i] }
            "--no-encrypt" { $noEncrypt = $true }
            "--hardware"   { $hardware = $RemainingArgs[++$i] }
            "--slot"       { $slot = $RemainingArgs[++$i] }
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

    if ($hardware -and $hardware -notin @("yubikey", "smartcard")) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unsupported --hardware provider '$hardware'"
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
    $storageMode = "local"
    $keyPresent = $true
    $hwProvider = $null
    $hwSlot = $null

    if ($hardware) {
        Initialize-HomeCaHardwareRoot -Provider $hardware -Slot $slot -KeyType $keyType -ConfigFile (Join-Path $rootDir "openssl.cnf") -Days $days -CertOut $crtFile
        $storageMode = $hardware
        $keyPresent = $false
        $hwProvider = $hardware
        $hwSlot = $slot
    } else {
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
    }

    $serial = Get-HomeCaCertSerial -CertPath $crtFile
    $notBefore = Get-HomeCaCertDateIso -CertPath $crtFile
    $notAfter = Get-HomeCaCertDateIso -CertPath $crtFile -EndDate
    $createdAt = Get-HomeCaUtcIso
    $subject = "/C=$country/O=$org/CN=$cn"

    $meta = [ordered]@{
        id                = "root"
        type              = "root"
        parent_type       = "self"
        parent_id         = "root"
        subject           = $subject
        common_name       = $cn
        org               = $org
        country           = $country
        key_type          = $keyType
        pathlen           = $null
        serial            = $serial
        not_before        = $notBefore
        not_after         = $notAfter
        no_encrypt        = if ($noEncrypt) { 1 } else { 0 }
        storage_mode      = $storageMode
        key_present       = $keyPresent
        offline_path      = $null
        hardware_provider = $hwProvider
        hardware_slot     = $hwSlot
        status            = "Active"
        created_at        = $createdAt
    }
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path (Join-Path $rootDir "ca-meta.json") -Encoding UTF8

    Write-HomeCaAuditLog -Action "root.init" -CaId "root" -Serial $serial -Subject $subject -Outcome "success" -Details "Initialized Root CA ($keyType, $days days, storage_mode:$storageMode)"
    if ($hardware) {
        Write-HomeCaAuditLog -Action "root.hardware-init" -CaId "root" -Serial $serial -Subject $subject -Outcome "success" -Details "Generated Root CA key on $hardware slot $slot"
    }
    Write-HomeCaInfo "Root CA initialized at $rootDir"
}

function Invoke-HomeCaRootOffload {
    param([string[]]$RemainingArgs)
    $toDir = ""
    $force = $false
    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--to"    { $toDir = $RemainingArgs[++$i] }
            "--force" { $force = $true }
            default   { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root offload': $($RemainingArgs[$i])" }
        }
    }
    if ([string]::IsNullOrWhiteSpace($toDir)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --to for 'root offload'"
    }

    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $localKey = Join-Path $rootDir "private/ca.key.pem"
    $localCrt = Join-Path $rootDir "certs/ca.crt.pem"
    $metaPath = Join-Path $rootDir "ca-meta.json"

    if (-not (Test-Path $localCrt) -or -not (Test-Path $metaPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Root CA is not initialized"
    }
    if (-not (Test-Path $localKey)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is already offline"
    }
    $dstKey = Join-Path $toDir "private/ca.key.pem"
    if ((Test-Path $dstKey) -and (-not $force)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Offline Root CA key already exists at $dstKey"
    }
    if (-not (Test-HomeCaKeyMatchesCert -KeyPath $localKey -CertPath $localCrt)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Local Root CA key does not match certificate"
    }

    New-Item -ItemType Directory -Path (Join-Path $toDir "certs"), (Join-Path $toDir "crl"), (Join-Path $toDir "newcerts") -Force | Out-Null
    Protect-HomeCaDirectory -Path (Join-Path $toDir "private")
    Copy-Item -Path $localKey -Destination $dstKey -Force
    Protect-HomeCaKeyFile -Path $dstKey
    Copy-Item -Path $localCrt -Destination (Join-Path $toDir "certs/ca.crt.pem") -Force
    Copy-Item -Path (Join-Path $rootDir "index.txt") -Destination (Join-Path $toDir "index.txt") -Force
    Copy-Item -Path (Join-Path $rootDir "serial") -Destination (Join-Path $toDir "serial") -Force
    Copy-Item -Path (Join-Path $rootDir "crlnumber") -Destination (Join-Path $toDir "crlnumber") -Force

    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    Write-HomeCaRootConfig -CaDir $toDir -Cn $meta.common_name -Org $meta.org -Country $meta.country -DefaultDays 3650 -IntPathLen "0" -OutFile (Join-Path $toDir "openssl.cnf")
    Copy-Item -Path $metaPath -Destination (Join-Path $toDir "ca-meta.json") -Force

    Remove-Item -Path $localKey -Force
    $meta | Add-Member -NotePropertyName "storage_mode" -NotePropertyValue "offline-media" -Force
    $meta | Add-Member -NotePropertyName "key_present" -NotePropertyValue $false -Force
    $meta | Add-Member -NotePropertyName "offline_path" -NotePropertyValue $toDir -Force
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path $metaPath -Encoding UTF8

    Write-HomeCaAuditLog -Action "root.offload" -CaId "root" -Serial $meta.serial -Subject $meta.subject -Outcome "success" -Details "Offloaded Root CA private key to $toDir"
}

function Restore-HomeCaRootKey {
    param([string[]]$RemainingArgs)
    $fromPath = ""
    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--from" { $fromPath = $RemainingArgs[++$i] }
            default  { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root restore': $($RemainingArgs[$i])" }
        }
    }
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $metaPath = Join-Path $rootDir "ca-meta.json"
    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    if ([string]::IsNullOrWhiteSpace($fromPath)) {
        $fromPath = $meta.offline_path
    }
    $resolvedKey = Resolve-HomeCaOfflineKeyPath -InputPath $fromPath
    if (-not $resolvedKey) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Offline Root CA private key not found at $fromPath"
    }
    if (-not (Test-HomeCaKeyMatchesCert -KeyPath $resolvedKey -CertPath (Join-Path $rootDir "certs/ca.crt.pem"))) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Offline private key does not match Root CA certificate"
    }
    $dstKey = Join-Path $rootDir "private/ca.key.pem"
    Protect-HomeCaDirectory -Path (Join-Path $rootDir "private")
    Copy-Item -Path $resolvedKey -Destination $dstKey -Force
    Protect-HomeCaKeyFile -Path $dstKey

    $meta | Add-Member -NotePropertyName "storage_mode" -NotePropertyValue "local" -Force
    $meta | Add-Member -NotePropertyName "key_present" -NotePropertyValue $true -Force
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path $metaPath -Encoding UTF8

    Write-HomeCaAuditLog -Action "root.restore" -CaId "root" -Serial $meta.serial -Subject $meta.subject -Outcome "success" -Details "Restored Root CA private key from $fromPath"
}

function Import-HomeCaRootToHardware {
    param([string[]]$RemainingArgs)
    $provider = ""
    $slot = "9c"
    $offlineKey = ""
    $removeLocal = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--provider"     { $provider = $RemainingArgs[++$i] }
            "--slot"         { $slot = $RemainingArgs[++$i] }
            "--offline-key"  { $offlineKey = $RemainingArgs[++$i] }
            "--remove-local" { $removeLocal = $true }
            default          { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root import-to-hardware': $($RemainingArgs[$i])" }
        }
    }
    if ([string]::IsNullOrWhiteSpace($provider)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --provider"
    }

    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $metaPath = Join-Path $rootDir "ca-meta.json"
    $crtPath = Join-Path $rootDir "certs/ca.crt.pem"
    $localKey = Join-Path $rootDir "private/ca.key.pem"

    $srcKey = if ($offlineKey) { Resolve-HomeCaOfflineKeyPath -InputPath $offlineKey } else { $localKey }
    if (-not $srcKey -or -not (Test-Path $srcKey)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is missing"
    }
    if (-not (Test-HomeCaKeyMatchesCert -KeyPath $srcKey -CertPath $crtPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Root CA private key does not match certificate"
    }

    Import-HomeCaKeyToHardware -Provider $provider -Slot $slot -KeyIn $srcKey -CertIn $crtPath
    if ($removeLocal -and (Test-Path $localKey)) {
        Remove-Item -Path $localKey -Force
    }
    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    $meta | Add-Member -NotePropertyName "storage_mode" -NotePropertyValue $provider -Force
    $meta | Add-Member -NotePropertyName "hardware_provider" -NotePropertyValue $provider -Force
    $meta | Add-Member -NotePropertyName "hardware_slot" -NotePropertyValue $slot -Force
    $meta | Add-Member -NotePropertyName "key_present" -NotePropertyValue (Test-Path $localKey) -Force
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path $metaPath -Encoding UTF8

    Write-HomeCaAuditLog -Action "root.hardware-import" -CaId "root" -Serial $meta.serial -Subject $meta.subject -Outcome "success" -Details "Imported Root CA key to $provider slot $slot"
}

function Sign-HomeCaIntermediateCsr {
    param([string[]]$RemainingArgs)
    $csrFile = ""
    $outFile = ""
    $days = 1825
    $pathlen = "0"
    $offlineKey = ""
    $hardware = ""
    $slot = ""

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--csr"         { $csrFile = $RemainingArgs[++$i] }
            "--out"         { $outFile = $RemainingArgs[++$i] }
            "--days"        { $days = [int]$RemainingArgs[++$i] }
            "--pathlen"     { $pathlen = $RemainingArgs[++$i] }
            "--offline-key" { $offlineKey = $RemainingArgs[++$i] }
            "--hardware"    { $hardware = $RemainingArgs[++$i] }
            "--slot"        { $slot = $RemainingArgs[++$i] }
            default         { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root sign-intermediate': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($csrFile) -or [string]::IsNullOrWhiteSpace($outFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --csr and --out are required"
    }
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $rootMeta = Get-Content (Join-Path $rootDir "ca-meta.json") -Raw | ConvertFrom-Json
    $localKey = Join-Path $rootDir "private/ca.key.pem"

    if (-not $hardware -and -not $offlineKey -and -not (Test-Path $localKey)) {
        if ($rootMeta.storage_mode -in @("yubikey", "smartcard")) {
            $hardware = $rootMeta.storage_mode
        }
    }
    if (-not $slot) {
        $slot = if ($rootMeta.hardware_slot) { $rootMeta.hardware_slot } else { "9c" }
    }

    $signCnf = Join-Path $rootDir "openssl.sign.cnf"
    Write-HomeCaRootConfig -CaDir $rootDir -Cn $rootMeta.common_name -Org $rootMeta.org -Country $rootMeta.country -DefaultDays $days -IntPathLen $pathlen -OutFile $signCnf

    if ($hardware) {
        try {
            Invoke-HomeCaHardwareSign -Provider $hardware -Slot $slot -ConfigFile $signCnf -Days $days -CsrIn $csrFile -CertOut $outFile
        } finally {
            Remove-Item -Path $signCnf -Force -ErrorAction SilentlyContinue
        }
    } else {
        $keyToUse = $localKey
        if ($offlineKey) {
            $keyToUse = Resolve-HomeCaOfflineKeyPath -InputPath $offlineKey
            if (-not $keyToUse) {
                Remove-Item -Path $signCnf -Force -ErrorAction SilentlyContinue
                Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Offline Root CA private key not found at $offlineKey"
            }
            $normalizedKey = $keyToUse -replace "\\", "/"
            $cnfText = Get-Content -Path $signCnf -Raw
            $cnfText = $cnfText -replace "(?m)^private_key.*$", "private_key = $normalizedKey"
            Set-Content -Path $signCnf -Value $cnfText -Encoding UTF8 -NoNewline
        } elseif (-not (Test-Path $keyToUse)) {
            Remove-Item -Path $signCnf -Force -ErrorAction SilentlyContinue
            Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is offline (missing $keyToUse)"
        }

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
