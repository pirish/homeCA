# OpenSSL configuration template rendering engine for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Format-HomeCaBasicConstraints {
    param([string]$PathLen = "0")
    if ([string]::IsNullOrWhiteSpace($PathLen) -or $PathLen -eq "none" -or $PathLen -eq "null") {
        return "CA:true"
    }
    if ($PathLen -match "^\d+$") {
        return "CA:true, pathlen:$PathLen"
    }
    Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid pathlen value '$PathLen'"
}

function Write-HomeCaRootConfig {
    param(
        [string]$CaDir,
        [string]$Cn,
        [string]$Org = "HomeCA",
        [string]$Country = "US",
        [int]$DefaultDays = 3650,
        [string]$IntPathLen = "0",
        [string]$OutFile = (Join-Path $CaDir "openssl.cnf")
    )
    $bc = Format-HomeCaBasicConstraints -PathLen $IntPathLen
    $tplPath = Join-Path $Script:HomeCaTemplatesDir "root-openssl.cnf.tpl"
    $normalizedDir = $CaDir -replace "\\", "/"
    $content = Get-Content -Path $tplPath -Raw
    $content = $content.Replace("__CA_DIR__", $normalizedDir).
                        Replace("__CN__", $Cn).
                        Replace("__ORG__", $Org).
                        Replace("__COUNTRY__", $Country).
                        Replace("__DEFAULT_DAYS__", $DefaultDays.ToString()).
                        Replace("__BASIC_CONSTRAINTS__", $bc)
    Set-Content -Path $OutFile -Value $content -Encoding UTF8 -NoNewline
}

function Write-HomeCaIntermediateConfig {
    param(
        [string]$CaDir,
        [string]$Cn,
        [string]$Org = "HomeCA",
        [string]$Country = "US",
        [int]$DefaultDays = 1825,
        [string]$PathLen = "0",
        [string]$OutFile = (Join-Path $CaDir "openssl.cnf")
    )
    $bc = Format-HomeCaBasicConstraints -PathLen $PathLen
    $tplPath = Join-Path $Script:HomeCaTemplatesDir "intermediate-openssl.cnf.tpl"
    $normalizedDir = $CaDir -replace "\\", "/"
    $content = Get-Content -Path $tplPath -Raw
    $content = $content.Replace("__CA_DIR__", $normalizedDir).
                        Replace("__CN__", $Cn).
                        Replace("__ORG__", $Org).
                        Replace("__COUNTRY__", $Country).
                        Replace("__DEFAULT_DAYS__", $DefaultDays.ToString()).
                        Replace("__BASIC_CONSTRAINTS__", $bc)
    Set-Content -Path $OutFile -Value $content -Encoding UTF8 -NoNewline
}

function ConvertTo-HomeCaNormalizedSans {
    param([string]$RawSans, [string]$DefaultCn)
    if ([string]::IsNullOrWhiteSpace($RawSans) -and -not [string]::IsNullOrWhiteSpace($DefaultCn)) {
        $RawSans = "DNS:$DefaultCn"
    }
    $parts = $RawSans -split ","
    $valid = @()
    foreach ($p in $parts) {
        $entry = $p.Trim()
        if ([string]::IsNullOrWhiteSpace($entry)) { continue }
        if ($entry -match "^DNS:[A-Za-z0-9.*_-]+$" -or $entry -match "^IP:[0-9a-fA-F.:]+$") {
            $valid += $entry
        } else {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid SAN entry '$entry'"
        }
    }
    if ($valid.Count -eq 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "At least one valid SAN entry is required"
    }
    return ($valid -join ", ")
}

function Write-HomeCaLeafExtConfig {
    param(
        [string]$ProfileName,
        [string]$SanList,
        [string]$OutFile
    )
    $nsType = ""
    $ku = ""
    $eku = ""
    switch ($ProfileName) {
        "server" {
            $nsType = "server"
            $ku = "digitalSignature, keyEncipherment"
            $eku = "serverAuth"
        }
        "client" {
            $nsType = "client, email"
            $ku = "digitalSignature"
            $eku = "clientAuth"
        }
        "both" {
            $nsType = "server, client"
            $ku = "digitalSignature, keyEncipherment"
            $eku = "serverAuth, clientAuth"
        }
        default {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unsupported profile '$ProfileName'"
        }
    }
    $tplPath = Join-Path $Script:HomeCaTemplatesDir "leaf-ext.cnf.tpl"
    $content = Get-Content -Path $tplPath -Raw
    $content = $content.Replace("__NS_CERT_TYPE__", $nsType).
                        Replace("__KEY_USAGE__", $ku).
                        Replace("__EXTENDED_KEY_USAGE__", $eku).
                        Replace("__SAN_LIST__", $SanList)
    Set-Content -Path $OutFile -Value $content -Encoding UTF8 -NoNewline
}

function Write-HomeCaCertManagerManifest {
    param(
        [string]$SecretName,
        [string]$SecretNamespace,
        [string]$IssuerKind,
        [string]$IssuerName,
        [string]$TlsCrtFile,
        [string]$TlsKeyFile,
        [string]$CaCrtFile,
        [string]$OutFile,
        [string]$PassphraseFile = $env:HOMECA_PASSPHRASE_FILE
    )
    if ($IssuerKind -ne "ClusterIssuer" -and $IssuerKind -ne "Issuer") {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid --issuer-kind '$IssuerKind' (expected ClusterIssuer or Issuer)"
    }
    $tplPath = Join-Path $Script:HomeCaTemplatesDir "cert-manager-issuer.yaml.tpl"
    if (-not (Test-Path $tplPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Missing template: $tplPath"
    }
    $tlsCrtB64 = ConvertTo-HomeCaBase64 -FilePath $TlsCrtFile
    $caCrtB64 = ConvertTo-HomeCaBase64 -FilePath $CaCrtFile

    $tmpKey = [System.IO.Path]::GetTempFileName()
    try {
        Export-HomeCaPrivateKeyFile -SourceKey $TlsKeyFile -DestinationKey $tmpKey -EncryptKey $false -PassphraseFile $PassphraseFile
        $tlsKeyB64 = ConvertTo-HomeCaBase64 -FilePath $tmpKey
    } finally {
        if (Test-Path $tmpKey) { Remove-Item -Path $tmpKey -Force }
    }

    $issuerNsLine = if ($IssuerKind -eq "Issuer") { "  namespace: $SecretNamespace`n" } else { "" }
    $content = Get-Content -Path $tplPath -Raw
    $content = $content.Replace("__SECRET_NAME__", $SecretName).
                        Replace("__SECRET_NAMESPACE__", $SecretNamespace).
                        Replace("__TLS_CRT_B64__", $tlsCrtB64).
                        Replace("__TLS_KEY_B64__", $tlsKeyB64).
                        Replace("__CA_CRT_B64__", $caCrtB64).
                        Replace("__ISSUER_KIND__", $IssuerKind).
                        Replace("__ISSUER_NAME__", $IssuerName).
                        Replace("__ISSUER_NAMESPACE_LINE__", $issuerNsLine)

    $parentDir = Split-Path -Parent $OutFile
    if ($parentDir -and -not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }
    Set-Content -Path $OutFile -Value $content -Encoding UTF8 -NoNewline
    Protect-HomeCaKeyFile -Path $OutFile
}
