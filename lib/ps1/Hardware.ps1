# Smart Card (PKCS#11) & YubiKey (PIV) hardware token provider adapter for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Resolve-HomeCaYubikeyTool {
    if ($env:HOMECA_YK_PIV_TOOL) {
        if (Test-Path $env:HOMECA_YK_PIV_TOOL) { return $env:HOMECA_YK_PIV_TOOL }
        $cmd = Get-Command $env:HOMECA_YK_PIV_TOOL -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        return $null
    }
    foreach ($name in @("yubico-piv-tool", "ykman")) {
        $cmd = Get-Command $name -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    return $null
}

function Resolve-HomeCaPkcs11Tool {
    if ($env:HOMECA_PKCS11_TOOL) {
        if (Test-Path $env:HOMECA_PKCS11_TOOL) { return $env:HOMECA_PKCS11_TOOL }
        $cmd = Get-Command $env:HOMECA_PKCS11_TOOL -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
        return $null
    }
    $cmd = Get-Command "pkcs11-tool" -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    return $null
}

function Test-HomeCaHardware {
    param([string[]]$RemainingArgs)
    $provider = "auto"
    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--provider" { $provider = $RemainingArgs[++$i] }
            default      { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'root hardware-check': $($RemainingArgs[$i])" }
        }
    }
    if ($provider -notin @("auto", "yubikey", "smartcard")) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid --provider '$provider' (expected auto, yubikey, or smartcard)"
    }

    $ykBin = Resolve-HomeCaYubikeyTool
    $p11Bin = Resolve-HomeCaPkcs11Tool
    $ykOk = ($null -ne $ykBin)
    $p11Ok = ($null -ne $p11Bin)

    $ready = switch ($provider) {
        "yubikey"   { $ykOk }
        "smartcard" { $p11Ok }
        "auto"      { $ykOk -or $p11Ok }
    }

    if ($env:HOMECA_OUTPUT_JSON -eq "1") {
        $report = [ordered]@{
            provider            = $provider
            ready               = $ready
            yubikey_available   = $ykOk
            smartcard_available = $p11Ok
            yubikey_tool        = if ($ykBin) { $ykBin } else { "" }
            pkcs11_tool         = if ($p11Bin) { $p11Bin } else { "" }
        }
        Write-Output ($report | ConvertTo-Json -Compress)
    }

    if (-not $ready) {
        [Console]::Error.WriteLine("[ERROR] Hardware token support ($provider) is unavailable on this host.")
        if (-not $ykOk) {
            [Console]::Error.WriteLine("[ERROR]   - YubiKey PIV: install 'yubico-piv-tool' (or 'ykman') and 'libykcs11'")
        }
        if (-not $p11Ok) {
            [Console]::Error.WriteLine("[ERROR]   - Smart Card PKCS#11: install 'opensc' ('pkcs11-tool' + 'opensc-pkcs11')")
        }
        exit $Script:EXIT_HARDWARE_UNAVAILABLE
    }
    Write-HomeCaInfo "Hardware token provider ($provider) is available"
}

function Resolve-HomeCaHardwareBin {
    param([string]$Provider)
    switch ($Provider) {
        "yubikey" {
            $b = Resolve-HomeCaYubikeyTool
            if (-not $b) { Stop-HomeCaWithError -ExitCode $Script:EXIT_HARDWARE_UNAVAILABLE -Message "YubiKey PIV tool ('yubico-piv-tool') is not installed" }
            return $b
        }
        "smartcard" {
            $b = Resolve-HomeCaPkcs11Tool
            if (-not $b) { Stop-HomeCaWithError -ExitCode $Script:EXIT_HARDWARE_UNAVAILABLE -Message "Smart card PKCS#11 tool ('pkcs11-tool') is not installed" }
            return $b
        }
        default {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unsupported hardware provider '$Provider'"
        }
    }
}

function Initialize-HomeCaHardwareRoot {
    param(
        [string]$Provider,
        [string]$Slot = "9c",
        [string]$KeyType = "ecdsa-p384",
        [string]$ConfigFile,
        [int]$Days = 3650,
        [string]$CertOut
    )
    Test-HomeCaHardware -RemainingArgs @("--provider", $Provider)
    $bin = Resolve-HomeCaHardwareBin -Provider $Provider
    $pubTmp = [System.IO.Path]::GetTempFileName()
    try {
        & $bin generate-key $Slot $KeyType $pubTmp
        if ($LASTEXITCODE -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Hardware token failed to generate key in slot $Slot"
        }
        & $bin self-sign-root $Slot $ConfigFile $Days.ToString() $CertOut
        if ($LASTEXITCODE -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Hardware token failed to self-sign Root CA certificate"
        }
    } finally {
        if (Test-Path $pubTmp) { Remove-Item -Path $pubTmp -Force }
    }
}

function Import-HomeCaKeyToHardware {
    param(
        [string]$Provider,
        [string]$Slot = "9c",
        [string]$KeyIn,
        [string]$CertIn
    )
    Test-HomeCaHardware -RemainingArgs @("--provider", $Provider)
    $bin = Resolve-HomeCaHardwareBin -Provider $Provider
    $tmpUnenc = [System.IO.Path]::GetTempFileName()
    try {
        Export-HomeCaPrivateKeyFile -SourceKey $KeyIn -DestinationKey $tmpUnenc -EncryptKey $false
        & $bin import-key $Slot $tmpUnenc $CertIn
        if ($LASTEXITCODE -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Hardware token failed to import Root CA key into slot $Slot"
        }
    } finally {
        if (Test-Path $tmpUnenc) { Remove-Item -Path $tmpUnenc -Force }
    }
}

function Invoke-HomeCaHardwareSign {
    param(
        [string]$Provider,
        [string]$Slot = "9c",
        [string]$ConfigFile,
        [int]$Days = 1825,
        [string]$CsrIn,
        [string]$CertOut
    )
    Test-HomeCaHardware -RemainingArgs @("--provider", $Provider)
    $bin = Resolve-HomeCaHardwareBin -Provider $Provider
    & $bin sign-csr $Slot $ConfigFile $Days.ToString() $CsrIn $CertOut
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Hardware token ($Provider slot $Slot) failed to sign Intermediate CSR"
    }
}
