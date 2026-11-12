# Common utilities for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

$Script:HomeCaRootDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$Script:HomeCaTemplatesDir = Join-Path $Script:HomeCaRootDir "templates"

$Script:EXIT_OK = 0
$Script:EXIT_CRYPTO_ERR = 1
$Script:EXIT_INVALID_ARGS = 2
$Script:EXIT_CONFLICT = 3
$Script:EXIT_OFFLINE_KEY = 4
$Script:EXIT_HARDWARE_UNAVAILABLE = 5
$Script:EXIT_TRUST_PRIVILEGE = 6

function Get-HomeCaWorkspaceDir {
    if ($env:HOMECA_DIR -and $env:HOMECA_DIR.Trim() -ne "") {
        return $env:HOMECA_DIR
    }
    return (Join-Path (Get-Location).Path "ca-workspace")
}

function Test-HomeCaNonInteractive {
    if ($env:HOMECA_NON_INTERACTIVE -eq "1" -or [Console]::IsInputRedirected -or -not [Environment]::UserInteractive) {
        return $true
    }
    return $false
}

function Write-HomeCaInfo {
    param([string]$Message)
    if ($env:HOMECA_OUTPUT_JSON -ne "1") {
        [Console]::Error.WriteLine("[INFO] $Message")
    }
}

function Stop-HomeCaWithError {
    param([int]$ExitCode, [string]$Message)
    [Console]::Error.WriteLine("[ERROR] $Message")
    exit $ExitCode
}

function Get-HomeCaUtcIso {
    return (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
}

function Initialize-HomeCaWorkspaceRoot {
    $ws = Get-HomeCaWorkspaceDir
    if (-not (Test-Path $ws)) {
        New-Item -ItemType Directory -Path $ws -Force | Out-Null
    }
    $invPath = Join-Path $ws "inventory.json"
    if (-not (Test-Path $invPath)) {
        $initInv = [ordered]@{
            version = "1.0"
            items   = @()
        }
        ($initInv | ConvertTo-Json -Depth 10) | Set-Content -Path $invPath -Encoding UTF8
    }
    $auditPath = Join-Path $ws "audit.jsonl"
    if (-not (Test-Path $auditPath)) {
        New-Item -ItemType File -Path $auditPath -Force | Out-Null
    }
}

function Protect-HomeCaDirectory {
    param([string]$Path)
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
    if ($IsLinux -or $IsMacOS) {
        & chmod 0700 $Path 2>$null
    }
}

function Protect-HomeCaKeyFile {
    param([string]$Path)
    if (Test-Path $Path) {
        if ($IsLinux -or $IsMacOS) {
            & chmod 0600 $Path 2>$null
        }
    }
}

function Write-HomeCaAuditLog {
    param(
        [string]$Action,
        [string]$CaId,
        [string]$Serial,
        [string]$Subject,
        [string]$Outcome,
        [string]$Details
    )
    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $entry = [ordered]@{
        timestamp = (Get-HomeCaUtcIso)
        action    = $Action
        ca_id     = $CaId
        serial    = $Serial
        subject   = $Subject
        outcome   = $Outcome
        details   = $Details
    }
    $line = $entry | ConvertTo-Json -Compress
    Add-Content -Path (Join-Path $ws "audit.jsonl") -Value $line -Encoding UTF8
}

function New-HomeCaPrivateKey {
    param(
        [string]$KeyPath,
        [string]$KeyType = "ecdsa-p256",
        [bool]$NoEncrypt = $true,
        [string]$PassphraseFile = $env:HOMECA_PASSPHRASE_FILE
    )
    $parentDir = Split-Path -Parent $KeyPath
    Protect-HomeCaDirectory -Path $parentDir

    $argsList = @("genpkey")
    switch ($KeyType) {
        "ecdsa-p384" { $argsList += @("-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-384") }
        "ecdsa-p256" { $argsList += @("-algorithm", "EC", "-pkeyopt", "ec_paramgen_curve:P-256") }
        "rsa-4096"   { $argsList += @("-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:4096") }
        "rsa-2048"   { $argsList += @("-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048") }
        default      { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unsupported key type: $KeyType" }
    }
    if (-not $NoEncrypt) {
        if ($PassphraseFile -and (Test-Path $PassphraseFile)) {
            $argsList += @("-aes256", "-pass", "file:$PassphraseFile")
        } else {
            $argsList += @("-aes256", "-pass", "pass:homeca-default-pass")
        }
    }
    $argsList += @("-out", $KeyPath)
    & openssl @argsList 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate private key at $KeyPath"
    }
    Protect-HomeCaKeyFile -Path $KeyPath
}

function Get-HomeCaCertSerial {
    param([string]$CertPath)
    $out = & openssl x509 -in $CertPath -noout -serial
    return ($out -replace "^serial=", "").Trim()
}

function Get-HomeCaCertDateIso {
    param([string]$CertPath, [switch]$EndDate)
    $flag = if ($EndDate) { "-enddate" } else { "-startdate" }
    $out = & openssl x509 -in $CertPath -noout $flag
    $raw = ($out -replace "^(notBefore|notAfter)=", "").Trim()
    $dt = [DateTime]::Parse(($raw -replace " GMT$", "Z")).ToUniversalTime()
    return $dt.ToString("yyyy-MM-ddTHH:mm:ssZ")
}

function ConvertTo-HomeCaBase64 {
    param([string]$FilePath)
    if (-not (Test-Path $FilePath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Cannot base64-encode missing file: $FilePath"
    }
    $bytes = [System.IO.File]::ReadAllBytes($FilePath)
    return [Convert]::ToBase64String($bytes)
}

function Test-HomeCaKeyMatchesCert {
    param(
        [string]$KeyPath,
        [string]$CertPath,
        [string]$PassphraseFile = $env:HOMECA_PASSPHRASE_FILE
    )
    if (-not (Test-Path $KeyPath) -or -not (Test-Path $CertPath)) {
        return $false
    }
    $rawKey = Get-Content -Path $KeyPath -Raw
    $keyArgs = @("pkey", "-in", $KeyPath, "-pubout")
    if ($rawKey -match "ENCRYPTED") {
        if ($PassphraseFile -and (Test-Path $PassphraseFile)) {
            $keyArgs += @("-passin", "file:$PassphraseFile")
        } else {
            $keyArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $keyPub = (& openssl @keyArgs 2>$null) -join "`n"
    $certPub = (& openssl x509 -in $CertPath -noout -pubkey 2>$null) -join "`n"
    return (-not [string]::IsNullOrWhiteSpace($keyPub) -and ($keyPub.Trim() -eq $certPub.Trim()))
}

function Export-HomeCaPrivateKeyFile {
    param(
        [string]$SourceKey,
        [string]$DestinationKey,
        [bool]$EncryptKey = $false,
        [string]$PassphraseFile = $env:HOMECA_PASSPHRASE_FILE
    )
    if (-not (Test-Path $SourceKey)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Source private key not found: $SourceKey"
    }
    $parentDir = Split-Path -Parent $DestinationKey
    if (-not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    $rawKey = Get-Content -Path $SourceKey -Raw
    $pkeyArgs = @("pkey", "-in", $SourceKey)
    if ($rawKey -match "ENCRYPTED") {
        if ($PassphraseFile -and (Test-Path $PassphraseFile)) {
            $pkeyArgs += @("-passin", "file:$PassphraseFile")
        } else {
            $pkeyArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    if ($EncryptKey) {
        if ($PassphraseFile -and (Test-Path $PassphraseFile)) {
            $pkeyArgs += @("-aes256", "-passout", "file:$PassphraseFile")
        } else {
            $pkeyArgs += @("-aes256", "-passout", "pass:homeca-default-pass")
        }
    }
    $pkeyArgs += @("-out", $DestinationKey)
    & openssl @pkeyArgs 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to export private key to $DestinationKey"
    }
    Protect-HomeCaKeyFile -Path $DestinationKey
}

function Get-HomeCaTrustTargetCertificates {
    param(
        [bool]$RootOnly = $false,
        [string]$CaFilter = ""
    )
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $rootCrt = Join-Path $rootDir "certs/ca.crt.pem"
    $rootMetaPath = Join-Path $rootDir "ca-meta.json"
    if (-not (Test-Path $rootCrt) -or -not (Test-Path $rootMetaPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Root CA is not initialized"
    }
    $rootMeta = Get-Content $rootMetaPath -Raw | ConvertFrom-Json
    $results = @()

    if (-not [string]::IsNullOrWhiteSpace($CaFilter)) {
        if ($CaFilter -eq "root") {
            $results += [PSCustomObject]@{ Id = "root"; Type = "root"; CertPath = $rootCrt; Serial = $rootMeta.serial; Subject = $rootMeta.subject }
            return $results
        }
        $intDir = Join-Path $ws "intermediates/$CaFilter"
        $intMetaPath = Join-Path $intDir "ca-meta.json"
        if (-not (Test-Path $intMetaPath)) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$CaFilter' does not exist"
        }
        $intMeta = Get-Content $intMetaPath -Raw | ConvertFrom-Json
        if ($intMeta.status -ne "Active") {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$CaFilter' is not Active"
        }
        $results += [PSCustomObject]@{ Id = $CaFilter; Type = "intermediate"; CertPath = (Join-Path $intDir "certs/intermediate.crt.pem"); Serial = $intMeta.serial; Subject = $intMeta.subject }
        return $results
    }

    $results += [PSCustomObject]@{ Id = "root"; Type = "root"; CertPath = $rootCrt; Serial = $rootMeta.serial; Subject = $rootMeta.subject }
    if ($RootOnly) {
        return $results
    }

    $intsDir = Join-Path $ws "intermediates"
    if (Test-Path $intsDir) {
        foreach ($d in (Get-ChildItem -Path $intsDir -Directory)) {
            $mp = Join-Path $d.FullName "ca-meta.json"
            $cp = Join-Path $d.FullName "certs/intermediate.crt.pem"
            if ((Test-Path $mp) -and (Test-Path $cp)) {
                $im = Get-Content $mp -Raw | ConvertFrom-Json
                if ($im.status -eq "Active") {
                    $results += [PSCustomObject]@{ Id = $im.id; Type = "intermediate"; CertPath = $cp; Serial = $im.serial; Subject = $im.subject }
                }
            }
        }
    }
    return $results
}

function Invoke-HomeCaWithLock {
    param([Parameter(Mandatory = $true)][scriptblock]$Action)
    $ws = Get-HomeCaWorkspaceDir
    if (-not (Test-Path $ws)) {
        New-Item -ItemType Directory -Force -Path $ws | Out-Null
    }
    if ($env:HOMECA_LOCK_HELD -eq "1") {
        return (& $Action)
    }
    $lockPath = Join-Path $ws ".homeca.lock"
    $stream = $null
    try {
        $stream = [System.IO.File]::Open($lockPath, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        $env:HOMECA_LOCK_HELD = "1"
        return (& $Action)
    } finally {
        $env:HOMECA_LOCK_HELD = $null
        if ($null -ne $stream) {
            $stream.Dispose()
        }
    }
}
