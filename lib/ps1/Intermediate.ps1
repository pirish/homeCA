# Intermediate Signing CA lifecycle operations for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Initialize-HomeCaIntermediate {
    param([string[]]$RemainingArgs)
    $name = ""
    $cn = ""
    $parent = "root"
    $pathlen = "0"
    $days = 1825
    $keyType = "ecdsa-p256"
    $offlineCsr = $false
    $offlineKey = ""
    $hardware = ""
    $slot = ""
    $noEncrypt = $false
    $force = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--name"        { $name = $RemainingArgs[++$i] }
            "--cn"          { $cn = $RemainingArgs[++$i] }
            "--parent"      { $parent = $RemainingArgs[++$i] }
            "--pathlen"     { $pathlen = $RemainingArgs[++$i] }
            "--days"        { $days = [int]$RemainingArgs[++$i] }
            "--key-type"    { $keyType = $RemainingArgs[++$i] }
            "--offline-csr" { $offlineCsr = $true }
            "--offline-key" { $offlineKey = $RemainingArgs[++$i] }
            "--hardware"    { $hardware = $RemainingArgs[++$i] }
            "--slot"        { $slot = $RemainingArgs[++$i] }
            "--no-encrypt"  { $noEncrypt = $true }
            "--force"       { $force = $true }
            default         { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'intermediate init': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($cn)) {
        if (Test-HomeCaNonInteractive) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --name and --cn are required for 'intermediate init'"
        }
        if ([string]::IsNullOrWhiteSpace($name)) { $name = Read-Host "Intermediate CA Slug" }
        if ([string]::IsNullOrWhiteSpace($cn))   { $cn = Read-Host "Intermediate CA Common Name" }
    }

    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $intDir = Join-Path $ws "intermediates/$name"

    if ((Test-Path $intDir) -and (-not $force)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Intermediate CA '$name' already exists"
    }
    if ($force -and (Test-Path $intDir)) {
        Remove-Item -Path $intDir -Recurse -Force
    }

    $org = "HomeCA"
    $country = "US"
    if (Test-Path (Join-Path $rootDir "ca-meta.json")) {
        $rm = Get-Content (Join-Path $rootDir "ca-meta.json") -Raw | ConvertFrom-Json
        $org = $rm.org
        $country = $rm.country
    }

    $parentType = "root"
    if ($parent -eq "root") {
        if (-not $offlineCsr) {
            if (-not (Test-Path (Join-Path $rootDir "certs/ca.crt.pem"))) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Root CA is not initialized"
            }
            $rootStorage = if ($rm -and $rm.storage_mode) { $rm.storage_mode } else { "local" }
            if (-not (Test-Path (Join-Path $rootDir "private/ca.key.pem")) -and -not $offlineKey -and -not $hardware -and ($rootStorage -notin @("yubikey", "smartcard"))) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_OFFLINE_KEY -Message "Root CA private key is offline"
            }
        }
    } else {
        $parentType = "intermediate"
        $pMetaPath = Join-Path $ws "intermediates/$parent/ca-meta.json"
        if (-not (Test-Path $pMetaPath)) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Parent Intermediate CA '$parent' does not exist"
        }
        $pMeta = Get-Content $pMetaPath -Raw | ConvertFrom-Json
        if ($pMeta.status -ne "Active") {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Parent Intermediate CA '$parent' is not Active"
        }
        if ($null -ne $pMeta.pathlen) {
            if ([int]$pMeta.pathlen -le 0) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Parent '$parent' has pathlen:$($pMeta.pathlen) and cannot sign subordinate intermediates"
            }
            if ($pathlen -eq "none" -or [int]$pathlen -ge [int]$pMeta.pathlen) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Subordinate pathlen ($pathlen) must be less than parent pathlen ($($pMeta.pathlen))"
            }
        }
    }

    New-Item -ItemType Directory -Path (Join-Path $intDir "certs"), (Join-Path $intDir "crl"), (Join-Path $intDir "csr"), (Join-Path $intDir "newcerts"), (Join-Path $intDir "issued") -Force | Out-Null
    Protect-HomeCaDirectory -Path (Join-Path $intDir "private")
    Set-Content -Path (Join-Path $intDir "index.txt") -Value "" -NoNewline
    Set-Content -Path (Join-Path $intDir "serial") -Value "1000`n" -NoNewline
    Set-Content -Path (Join-Path $intDir "crlnumber") -Value "1000`n" -NoNewline

    Write-HomeCaIntermediateConfig -CaDir $intDir -Cn $cn -Org $org -Country $country -DefaultDays $days -PathLen $pathlen

    $keyFile = Join-Path $intDir "private/intermediate.key.pem"
    $csrFile = Join-Path $intDir "csr/intermediate.csr.pem"
    $crtFile = Join-Path $intDir "certs/intermediate.crt.pem"

    New-HomeCaPrivateKey -KeyPath $keyFile -KeyType $keyType -NoEncrypt $noEncrypt

    $reqArgs = @("req", "-config", (Join-Path $intDir "openssl.cnf"), "-new", "-sha256", "-key", $keyFile)
    if (-not $noEncrypt) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $reqArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $reqArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $reqArgs += @("-out", $csrFile)
    & openssl @reqArgs 2>$null
    if ($LASTEXITCODE -ne 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate CSR for '$name'"
    }

    $createdAt = Get-HomeCaUtcIso
    $subject = "/C=$country/O=$org/CN=$cn"
    $parsedPathlen = if ($pathlen -eq "none" -or $pathlen -eq "null") { $null } else { [int]$pathlen }

    if ($offlineCsr) {
        $meta = [ordered]@{
            id          = $name
            type        = "intermediate"
            parent_type = $parentType
            parent_id   = $parent
            subject     = $subject
            common_name = $cn
            org         = $org
            country     = $country
            key_type    = $keyType
            pathlen     = $parsedPathlen
            serial      = $null
            not_before  = $null
            not_after   = $null
            no_encrypt  = if ($noEncrypt) { 1 } else { 0 }
            status      = "PendingCSR"
            created_at  = $createdAt
        }
        ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path (Join-Path $intDir "ca-meta.json") -Encoding UTF8
        Write-HomeCaAuditLog -Action "intermediate.init" -CaId $name -Serial "CSR" -Subject $subject -Outcome "success" -Details "Generated offline CSR for '$name'"
        return
    }

    if ($parent -eq "root") {
        $signArgs = @("--csr", $csrFile, "--out", $crtFile, "--days", $days.ToString(), "--pathlen", $pathlen)
        if ($offlineKey) { $signArgs += @("--offline-key", $offlineKey) }
        if ($hardware)   { $signArgs += @("--hardware", $hardware) }
        if ($slot)       { $signArgs += @("--slot", $slot) }
        Sign-HomeCaIntermediateCsr -RemainingArgs $signArgs
    } else {
        $pDir = Join-Path $ws "intermediates/$parent"
        $pMeta = Get-Content (Join-Path $pDir "ca-meta.json") -Raw | ConvertFrom-Json
        $signCnf = Join-Path $pDir "openssl.sign.cnf"
        Write-HomeCaIntermediateConfig -CaDir $pDir -Cn $pMeta.common_name -Org $pMeta.org -Country $pMeta.country -DefaultDays $days -PathLen $pathlen -OutFile $signCnf
        $caArgs = @("ca", "-batch", "-config", $signCnf)
        if ($pMeta.no_encrypt -ne 1) {
            if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
                $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
            } else {
                $caArgs += @("-passin", "pass:homeca-default-pass")
            }
        }
        $caArgs += @("-extensions", "v3_intermediate_ca", "-days", $days.ToString(), "-notext", "-md", "sha256", "-in", $csrFile, "-out", $crtFile)
        & openssl @caArgs 2>$null
        $code = $LASTEXITCODE
        Remove-Item -Path $signCnf -Force -ErrorAction SilentlyContinue
        if ($code -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Parent Intermediate CA '$parent' failed to sign '$name'"
        }
    }

    Complete-HomeCaIntermediateActivation -Name $name -ParentType $parentType -Parent $parent -Subject $subject -Cn $cn -Org $org -Country $country -KeyType $keyType -Pathlen $parsedPathlen -NoEncrypt $noEncrypt -CreatedAt $createdAt
}

function Complete-HomeCaIntermediateActivation {
    param(
        [string]$Name,
        [string]$ParentType,
        [string]$Parent,
        [string]$Subject,
        [string]$Cn,
        [string]$Org,
        [string]$Country,
        [string]$KeyType,
        $Pathlen,
        [bool]$NoEncrypt,
        [string]$CreatedAt
    )
    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $intDir = Join-Path $ws "intermediates/$Name"
    $crtFile = Join-Path $intDir "certs/intermediate.crt.pem"
    $chainFile = Join-Path $intDir "certs/chain.pem"
    $rootChainFile = Join-Path $intDir "certs/root-chain.pem"

    $crtContent = Get-Content $crtFile -Raw
    if ($Parent -eq "root") {
        Set-Content -Path $chainFile -Value $crtContent -Encoding UTF8 -NoNewline
        $rootCrtPath = Join-Path $rootDir "certs/ca.crt.pem"
        if (Test-Path $rootCrtPath) {
            $rootContent = Get-Content $rootCrtPath -Raw
            Set-Content -Path $rootChainFile -Value ($crtContent + $rootContent) -Encoding UTF8 -NoNewline
        } else {
            Set-Content -Path $rootChainFile -Value $crtContent -Encoding UTF8 -NoNewline
        }
    } else {
        $pChain = Get-Content (Join-Path $ws "intermediates/$Parent/certs/chain.pem") -Raw
        $pRootChain = Get-Content (Join-Path $ws "intermediates/$Parent/certs/root-chain.pem") -Raw
        Set-Content -Path $chainFile -Value ($crtContent + $pChain) -Encoding UTF8 -NoNewline
        Set-Content -Path $rootChainFile -Value ($crtContent + $pRootChain) -Encoding UTF8 -NoNewline
    }

    $serial = Get-HomeCaCertSerial -CertPath $crtFile
    $notBefore = Get-HomeCaCertDateIso -CertPath $crtFile
    $notAfter = Get-HomeCaCertDateIso -CertPath $crtFile -EndDate

    $meta = [ordered]@{
        id          = $Name
        type        = "intermediate"
        parent_type = $ParentType
        parent_id   = $Parent
        subject     = $Subject
        common_name = $Cn
        org         = $Org
        country     = $Country
        key_type    = $KeyType
        pathlen     = $Pathlen
        serial      = $serial
        not_before  = $notBefore
        not_after   = $notAfter
        no_encrypt  = if ($NoEncrypt) { 1 } else { 0 }
        status      = "Active"
        created_at  = $CreatedAt
    }
    ($meta | ConvertTo-Json -Depth 5) | Set-Content -Path (Join-Path $intDir "ca-meta.json") -Encoding UTF8

    $caArgs = @("ca", "-config", (Join-Path $intDir "openssl.cnf"))
    if (-not $NoEncrypt) {
        if ($env:HOMECA_PASSPHRASE_FILE -and (Test-Path $env:HOMECA_PASSPHRASE_FILE)) {
            $caArgs += @("-passin", "file:$($env:HOMECA_PASSPHRASE_FILE)")
        } else {
            $caArgs += @("-passin", "pass:homeca-default-pass")
        }
    }
    $caArgs += @("-gencrl", "-out", (Join-Path $intDir "crl/intermediate.crl.pem"))
    & openssl @caArgs 2>$null

    Write-HomeCaAuditLog -Action "intermediate.init" -CaId $Name -Serial $serial -Subject $Subject -Outcome "success" -Details "Initialized Intermediate CA '$Name' under '$Parent'"
}

function Import-HomeCaIntermediateCert {
    param([string[]]$RemainingArgs)
    $name = ""
    $certPath = ""
    $rootCertPath = ""

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--name"      { $name = $RemainingArgs[++$i] }
            "--cert"      { $certPath = $RemainingArgs[++$i] }
            "--root-cert" { $rootCertPath = $RemainingArgs[++$i] }
            default       { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'intermediate import-cert': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($name) -or [string]::IsNullOrWhiteSpace($certPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Both --name and --cert are required"
    }
    $ws = Get-HomeCaWorkspaceDir
    $intDir = Join-Path $ws "intermediates/$name"
    $metaPath = Join-Path $intDir "ca-meta.json"
    if (-not (Test-Path $metaPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$name' does not exist"
    }
    if ($rootCertPath -and (Test-Path $rootCertPath)) {
        New-Item -ItemType Directory -Path (Join-Path $ws "root/certs") -Force | Out-Null
        Copy-Item -Path $rootCertPath -Destination (Join-Path $ws "root/certs/ca.crt.pem") -Force
    }
    Copy-Item -Path $certPath -Destination (Join-Path $intDir "certs/intermediate.crt.pem") -Force
    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    Complete-HomeCaIntermediateActivation -Name $name -ParentType $meta.parent_type -Parent $meta.parent_id -Subject $meta.subject -Cn $meta.common_name -Org $meta.org -Country $meta.country -KeyType $meta.key_type -Pathlen $meta.pathlen -NoEncrypt ($meta.no_encrypt -eq 1) -CreatedAt $meta.created_at
}

function Get-HomeCaIntermediateList {
    $ws = Get-HomeCaWorkspaceDir
    $intsDir = Join-Path $ws "intermediates"
    $items = @()
    if (Test-Path $intsDir) {
        $dirs = Get-ChildItem -Path $intsDir -Directory
        foreach ($d in $dirs) {
            $mp = Join-Path $d.FullName "ca-meta.json"
            if (Test-Path $mp) {
                $items += (Get-Content $mp -Raw | ConvertFrom-Json)
            }
        }
    }
    if ($env:HOMECA_OUTPUT_JSON -eq "1") {
        Write-Output ($items | ConvertTo-Json -Depth 5)
        return
    }
    foreach ($it in $items) {
        $topo = if ($it.parent_type -eq "root") { "parallel" } else { "series" }
        Write-Output ("{0,-18} {1,-12} {2,-16} {3,-8} {4,-12} {5}" -f $it.id, $topo, $it.parent_id, $it.pathlen, $it.status, $it.common_name)
    }
}

function Export-HomeCaIntermediate {
    param([string[]]$RemainingArgs)
    $name = ""
    $outDir = ""
    $excludeRoot = $false
    $encryptKey = $false
    $pkcs12 = $false
    $pkcs12Pass = ""
    $certManager = $false
    $manifestOut = ""
    $issuerKind = "ClusterIssuer"
    $issuerName = ""
    $secretName = ""
    $namespace = ""
    $force = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--name"         { $name = $RemainingArgs[++$i] }
            "--out-dir"      { $outDir = $RemainingArgs[++$i] }
            "--exclude-root" { $excludeRoot = $true }
            "--encrypt-key"  { $encryptKey = $true }
            "--pkcs12"       { $pkcs12 = $true }
            "--pfx"          { $pkcs12 = $true }
            "--pkcs12-pass"  { $pkcs12Pass = $RemainingArgs[++$i] }
            "--cert-manager" { $certManager = $true }
            "--manifest-out" { $manifestOut = $RemainingArgs[++$i]; $certManager = $true }
            "--issuer-kind"  { $issuerKind = $RemainingArgs[++$i] }
            "--issuer-name"  { $issuerName = $RemainingArgs[++$i] }
            "--secret-name"  { $secretName = $RemainingArgs[++$i] }
            "--namespace"    { $namespace = $RemainingArgs[++$i] }
            "--force"        { $force = $true }
            default          { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'intermediate export': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($name)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --name for 'intermediate export'"
    }
    if ([string]::IsNullOrWhiteSpace($outDir) -and [string]::IsNullOrWhiteSpace($manifestOut)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Either --out-dir or --manifest-out is required for 'intermediate export'"
    }
    if ($issuerKind -ne "ClusterIssuer" -and $issuerKind -ne "Issuer") {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid --issuer-kind '$issuerKind' (expected ClusterIssuer or Issuer)"
    }

    $ws = Get-HomeCaWorkspaceDir
    $rootDir = Join-Path $ws "root"
    $intDir = Join-Path $ws "intermediates/$name"
    $metaPath = Join-Path $intDir "ca-meta.json"
    if (-not (Test-Path $metaPath)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$name' does not exist"
    }
    $meta = Get-Content $metaPath -Raw | ConvertFrom-Json
    if ($meta.status -ne "Active") {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Intermediate CA '$name' is not Active"
    }

    $srcCrt = Join-Path $intDir "certs/intermediate.crt.pem"
    $srcKey = Join-Path $intDir "private/intermediate.key.pem"
    $srcRootCrt = Join-Path $rootDir "certs/ca.crt.pem"
    $srcChain = if ($excludeRoot) { Join-Path $intDir "certs/chain.pem" } else { Join-Path $intDir "certs/root-chain.pem" }

    if ([string]::IsNullOrWhiteSpace($issuerName)) { $issuerName = "$name-ca-issuer" }
    if ([string]::IsNullOrWhiteSpace($secretName)) { $secretName = "$name-ca-secret" }
    if ([string]::IsNullOrWhiteSpace($namespace)) {
        $namespace = if ($issuerKind -eq "ClusterIssuer") { "cert-manager" } else { "default" }
    }
    if ($certManager -and [string]::IsNullOrWhiteSpace($manifestOut) -and -not [string]::IsNullOrWhiteSpace($outDir)) {
        $manifestOut = Join-Path $outDir "cert-manager-issuer.yaml"
    }

    if (-not $force) {
        if (-not [string]::IsNullOrWhiteSpace($outDir)) {
            foreach ($f in @("intermediate.crt.pem", "intermediate.key.pem", "fullchain.pem", "ca.crt.pem")) {
                $target = Join-Path $outDir $f
                if (Test-Path $target) {
                    Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Export file already exists: $target. Use --force to overwrite."
                }
            }
            if ($pkcs12 -and (Test-Path (Join-Path $outDir "intermediate.p12"))) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Export file already exists: $(Join-Path $outDir 'intermediate.p12')."
            }
        }
        if (-not [string]::IsNullOrWhiteSpace($manifestOut) -and (Test-Path $manifestOut)) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Manifest file already exists: $manifestOut. Use --force to overwrite."
        }
    }

    if (-not [string]::IsNullOrWhiteSpace($outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
        Copy-Item -Path $srcCrt -Destination (Join-Path $outDir "intermediate.crt.pem") -Force
        Copy-Item -Path $srcChain -Destination (Join-Path $outDir "fullchain.pem") -Force
        Copy-Item -Path $srcRootCrt -Destination (Join-Path $outDir "ca.crt.pem") -Force
        Export-HomeCaPrivateKeyFile -SourceKey $srcKey -DestinationKey (Join-Path $outDir "intermediate.key.pem") -EncryptKey $encryptKey

        if ($pkcs12) {
            $tmpKey = Join-Path $outDir ".tmp.key.pem"
            Export-HomeCaPrivateKeyFile -SourceKey $srcKey -DestinationKey $tmpKey -EncryptKey $false
            $p12Path = Join-Path $outDir "intermediate.p12"
            & openssl pkcs12 -export -inkey $tmpKey -in $srcCrt -certfile $srcChain -passout "pass:$pkcs12Pass" -out $p12Path 2>$null
            $code = $LASTEXITCODE
            Remove-Item -Path $tmpKey -Force -ErrorAction SilentlyContinue
            if ($code -ne 0) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to export PKCS#12 archive for '$name'"
            }
            Protect-HomeCaKeyFile -Path $p12Path
        }
    }

    if ($certManager -and -not [string]::IsNullOrWhiteSpace($manifestOut)) {
        Write-HomeCaCertManagerManifest -SecretName $secretName -SecretNamespace $namespace -IssuerKind $issuerKind -IssuerName $issuerName -TlsCrtFile $srcChain -TlsKeyFile $srcKey -CaCrtFile $srcRootCrt -OutFile $manifestOut
    }

    Write-HomeCaAuditLog -Action "intermediate.export" -CaId $name -Serial $meta.serial -Subject $meta.subject -Outcome "success" -Details "Exported Intermediate CA '$name' (out_dir:$outDir, cert_manager:$certManager)"
}
