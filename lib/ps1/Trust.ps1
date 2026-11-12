# Windows Certificate Store, Active Directory Domain Controller Publishing, and Java Keystore operations for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Test-HomeCaJavaStorePassword {
    param([string]$StorePass)
    if ([string]::IsNullOrEmpty($StorePass) -or $StorePass.Length -lt 6) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Java keystore password (--storepass) must be at least 6 characters long"
    }
}

function Install-HomeCaWindowsTrust {
    param([string[]]$RemainingArgs)
    $scope = "LocalMachine"
    $rootOnly = $false
    $caFilter = ""

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--scope"     { $scope = $RemainingArgs[++$i] }
            "--root-only" { $rootOnly = $true }
            "--ca"        { $caFilter = $RemainingArgs[++$i] }
            default       { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'trust install-os': $($RemainingArgs[$i])" }
        }
    }

    if ($scope -notin @("LocalMachine", "CurrentUser")) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Invalid Windows Certificate Store --scope '$scope' (expected LocalMachine or CurrentUser)"
    }

    $targets = Get-HomeCaTrustTargetCertificates -RootOnly $rootOnly -CaFilter $caFilter
    foreach ($t in $targets) {
        $storeName = if ($t.Id -eq "root") { "Root" } else { "CA" }
        $storeLocation = "Cert:\$scope\$storeName"

        if ($env:HOMECA_WIN_STORE_MOCK_DIR) {
            $mockDir = Join-Path $env:HOMECA_WIN_STORE_MOCK_DIR "$scope/$storeName"
            New-Item -ItemType Directory -Path $mockDir -Force | Out-Null
            Copy-Item -Path $t.CertPath -Destination (Join-Path $mockDir "$($t.Id).crt.pem") -Force
        } else {
            try {
                Import-Certificate -FilePath $t.CertPath -CertStoreLocation $storeLocation | Out-Null
            } catch {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_TRUST_PRIVILEGE -Message "Failed to import '$($t.Id)' into $storeLocation (ensure Administrator elevation for LocalMachine)"
            }
        }
        Write-HomeCaAuditLog -Action "trust.install-os" -CaId $t.Id -Serial $t.Serial -Subject $t.Subject -Outcome "success" -Details "Imported CA '$($t.Id)' into $storeLocation"
        Write-HomeCaInfo "Imported '$($t.Id)' into $storeLocation"
    }
}

function Publish-HomeCaActiveDirectory {
    param([string[]]$RemainingArgs)
    $dcHost = ""
    $rootOnly = $false
    $caFilter = ""
    $ntauth = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--dc"        { $dcHost = $RemainingArgs[++$i] }
            "--root-only" { $rootOnly = $true }
            "--ca"        { $caFilter = $RemainingArgs[++$i] }
            "--ntauth"    { $ntauth = $true }
            default       { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'trust publish-ad': $($RemainingArgs[$i])" }
        }
    }

    $targets = Get-HomeCaTrustTargetCertificates -RootOnly $rootOnly -CaFilter $caFilter
    $pubCmd = if ($env:HOMECA_AD_PUBLISH_CMD) { $env:HOMECA_AD_PUBLISH_CMD } else { "certutil.exe" }

    foreach ($t in $targets) {
        $container = if ($t.Id -eq "root") { "RootCA" } else { "SubCA" }
        $containersToPublish = @($container)
        if ($t.Id -ne "root" -and $ntauth) {
            $containersToPublish += "NTAuthCA"
        }

        foreach ($c in $containersToPublish) {
            if ($env:HOMECA_AD_PUBLISH_CMD) {
                $cmdArgs = @("-dspublish", "-f", $t.CertPath, $c)
                if ($dcHost) { $cmdArgs += $dcHost }
                & $pubCmd @cmdArgs 2>$null
                if ($LASTEXITCODE -ne 0) {
                    Write-HomeCaAuditLog -Action "trust.publish-ad" -CaId $t.Id -Serial $t.Serial -Subject $t.Subject -Outcome "failure" -Details "Failed to publish '$($t.Id)' to AD $c (dc:$dcHost)"
                    Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to publish '$($t.Id)' to AD container '$c'"
                }
            } elseif ($dcHost) {
                $certBytes = [System.IO.File]::ReadAllBytes($t.CertPath)
                try {
                    Invoke-Command -ComputerName $dcHost -ScriptBlock {
                        param($bytes, $cont)
                        $tmp = [System.IO.Path]::GetTempFileName()
                        try {
                            [System.IO.File]::WriteAllBytes($tmp, $bytes)
                            & certutil.exe -dspublish -f $tmp $cont | Out-Null
                            if ($LASTEXITCODE -ne 0) { throw "certutil -dspublish exited with $LASTEXITCODE" }
                        } finally {
                            Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
                        }
                    } -ArgumentList $certBytes, $c
                } catch {
                    Write-HomeCaAuditLog -Action "trust.publish-ad" -CaId $t.Id -Serial $t.Serial -Subject $t.Subject -Outcome "failure" -Details "Failed remote publish of '$($t.Id)' to $c on $dcHost"
                    Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to publish '$($t.Id)' to Domain Controller '$dcHost' ($c)"
                }
            } else {
                & certutil.exe -dspublish -f $t.CertPath $c 2>$null
                if ($LASTEXITCODE -ne 0) {
                    Write-HomeCaAuditLog -Action "trust.publish-ad" -CaId $t.Id -Serial $t.Serial -Subject $t.Subject -Outcome "failure" -Details "Failed to publish '$($t.Id)' to AD $c"
                    Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to publish '$($t.Id)' to Active Directory container '$c'"
                }
            }
            Write-HomeCaAuditLog -Action "trust.publish-ad" -CaId $t.Id -Serial $t.Serial -Subject $t.Subject -Outcome "success" -Details "Published '$($t.Id)' to AD $c (dc:$dcHost)"
            Write-HomeCaInfo "Published '$($t.Id)' to Active Directory container '$c'"
        }
    }
}

function New-HomeCaJavaKeystore {
    param([string[]]$RemainingArgs)
    $outFile = ""
    $format = "pkcs12"
    $storePass = "changeit"
    $rootOnly = $false
    $caFilter = ""
    $leafSlug = ""
    $customAlias = ""
    $mergeSystem = $false
    $force = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--out"                  { $outFile = $RemainingArgs[++$i] }
            "--format"               { $format = $RemainingArgs[++$i].ToLowerInvariant() }
            "--storepass"            { $storePass = $RemainingArgs[++$i] }
            "--root-only"            { $rootOnly = $true }
            "--ca"                   { $caFilter = $RemainingArgs[++$i] }
            "--leaf"                 { $leafSlug = $RemainingArgs[++$i] }
            "--alias"                { $customAlias = $RemainingArgs[++$i] }
            "--merge-system-cacerts" { $mergeSystem = $true }
            "--force"                { $force = $true }
            default                  { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'trust java-keystore': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($outFile)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --out for 'trust java-keystore'"
    }
    Test-HomeCaJavaStorePassword -StorePass $storePass
    if ($format -notin @("pkcs12", "jks")) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unsupported --format '$format' (expected pkcs12 or jks)"
    }
    if ((Test-Path $outFile) -and (-not $force)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_CONFLICT -Message "Keystore file already exists at $outFile. Use --force to overwrite."
    }

    $parentDir = Split-Path -Parent $outFile
    if ($parentDir -and -not (Test-Path $parentDir)) {
        New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
    }

    if ($leafSlug) {
        if (-not $caFilter) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "--ca <intermediate-slug> is required when --leaf is specified"
        }
        $ws = Get-HomeCaWorkspaceDir
        $intDir = Join-Path $ws "intermediates/$caFilter"
        $leafCrt = Join-Path $intDir "issued/$leafSlug/certs/$leafSlug.crt.pem"
        $leafKey = Join-Path $intDir "issued/$leafSlug/private/$leafSlug.key.pem"
        $rootChain = Join-Path $intDir "certs/root-chain.pem"
        if (-not (Test-Path $leafCrt) -or -not (Test-Path $leafKey)) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Issued leaf certificate '$leafSlug' not found under '$caFilter'"
        }
        $alias = if ($customAlias) { $customAlias } else { $leafSlug }
        $tmpKey = [System.IO.Path]::GetTempFileName()
        try {
            Export-HomeCaPrivateKeyFile -SourceKey $leafKey -DestinationKey $tmpKey -EncryptKey $false
            & openssl pkcs12 -export -inkey $tmpKey -in $leafCrt -certfile $rootChain -name $alias -passout "pass:$storePass" -out $outFile 2>$null
            if ($LASTEXITCODE -ne 0) {
                Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate Java identity keystore at $outFile"
            }
        } finally {
            Remove-Item -Path $tmpKey -Force -ErrorAction SilentlyContinue
        }
        Protect-HomeCaKeyFile -Path $outFile
        Write-HomeCaAuditLog -Action "trust.java-keystore" -CaId $caFilter -Serial (Get-HomeCaCertSerial -CertPath $leafCrt) -Subject $leafSlug -Outcome "success" -Details "Generated Java identity keystore at $outFile"
        return
    }

    $targets = Get-HomeCaTrustTargetCertificates -RootOnly $rootOnly -CaFilter $caFilter
    $combinedPem = [System.IO.Path]::GetTempFileName()
    try {
        $pemContent = ""
        foreach ($t in $targets) {
            $pemContent += (Get-Content -Path $t.CertPath -Raw)
        }
        Set-Content -Path $combinedPem -Value $pemContent -Encoding UTF8 -NoNewline
        $alias = if ($customAlias) { $customAlias } else { "homeca-trust" }
        & openssl pkcs12 -export -nokeys -in $combinedPem -name $alias -passout "pass:$storePass" -out $outFile 2>$null
        if ($LASTEXITCODE -ne 0) {
            Stop-HomeCaWithError -ExitCode $Script:EXIT_CRYPTO_ERR -Message "Failed to generate Java PKCS#12 truststore at $outFile"
        }
    } finally {
        Remove-Item -Path $combinedPem -Force -ErrorAction SilentlyContinue
    }
    if ($storePass -ne "changeit") {
        Protect-HomeCaKeyFile -Path $outFile
    }
    Write-HomeCaAuditLog -Action "trust.java-keystore" -CaId $(if ($caFilter) { $caFilter } else { "all" }) -Serial "TRUSTSTORE" -Subject "Java Truststore ($format)" -Outcome "success" -Details "Generated Java $format truststore at $outFile"
}
