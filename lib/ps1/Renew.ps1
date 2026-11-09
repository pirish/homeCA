# Certificate Inventory, Expiration Inspection, and Renewal Workflow for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Get-HomeCaRenewalStatus {
    param([string[]]$RemainingArgs)
    $filterCa = ""
    $expiringWithin = 30
    $onlyExpiring = $false

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--ca"              { $filterCa = $RemainingArgs[++$i] }
            "--expiring-within" { $expiringWithin = [int]$RemainingArgs[++$i] }
            "--only-expiring"   { $onlyExpiring = $true }
            default             { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'renew status': $($RemainingArgs[$i])" }
        }
    }

    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $inv = Get-Content (Join-Path $ws "inventory.json") -Raw | ConvertFrom-Json
    $nowUtc = (Get-Date).ToUniversalTime()
    $results = @()

    foreach ($it in $inv.items) {
        if ($filterCa -and $it.ca_id -ne $filterCa) { continue }
        $expUtc = [DateTime]::Parse($it.not_after).ToUniversalTime()
        $remDays = [Math]::Floor(($expUtc - $nowUtc).TotalDays)
        $effStatus = "Active"
        if ($it.status -eq "Revoked") {
            $effStatus = "Revoked"
        } elseif ($nowUtc -ge $expUtc) {
            $effStatus = "Expired"
        } elseif ($remDays -le $expiringWithin) {
            $effStatus = "ExpiringSoon"
        }

        if ($onlyExpiring -and ($effStatus -notin @("ExpiringSoon", "Expired"))) {
            continue
        }

        $enriched = $it | Select-Object *, @{Name="remaining_days";Expression={$remDays}}, @{Name="effective_status";Expression={$effStatus}}
        $results += $enriched
    }

    if ($env:HOMECA_OUTPUT_JSON -eq "1") {
        Write-Output (ConvertTo-Json -InputObject @($results) -Depth 6)
        return
    }

    if ($results.Count -eq 0) {
        Write-Output "No matching certificates found in $ws"
        return
    }

    Write-Output ("{0,-14} {1,-10} {2,-22} {3,-10} {4,-14} {5,-10} {6}" -f "CA", "SERIAL", "NAME/CN", "PROFILE", "STATUS", "DAYS LEFT", "EXPIRES")
    foreach ($r in $results) {
        Write-Output ("{0,-14} {1,-10} {2,-22} {3,-10} {4,-14} {5,-10} {6}" -f $r.ca_id, $r.serial, $r.slug, $r.profile, $r.effective_status, $r.remaining_days, $r.not_after)
    }
}

function Invoke-HomeCaCertificateRenewal {
    param([string[]]$RemainingArgs)
    $caSlug = ""
    $name = ""
    $days = 0
    $reuseKey = $false
    $revokeOld = $false
    $fullChain = $false
    $includeRoot = $false
    $pkcs12 = $false
    $pkcs12Pass = ""

    for ($i = 0; $i -lt $RemainingArgs.Count; $i++) {
        switch ($RemainingArgs[$i]) {
            "--ca"           { $caSlug = $RemainingArgs[++$i] }
            "--name"         { $name = $RemainingArgs[++$i] }
            "--days"         { $days = [int]$RemainingArgs[++$i] }
            "--reuse-key"    { $reuseKey = $true }
            "--revoke-old"   { $revokeOld = $true }
            "--full-chain"   { $fullChain = $true }
            "--include-root" { $includeRoot = $true }
            "--pkcs12"       { $pkcs12 = $true }
            "--pfx"          { $pkcs12 = $true }
            "--pkcs12-pass"  { $pkcs12Pass = $RemainingArgs[++$i] }
            default          { Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Unknown option for 'cert renew': $($RemainingArgs[$i])" }
        }
    }

    if ([string]::IsNullOrWhiteSpace($name)) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "Missing required flag --name for 'cert renew'"
    }

    Initialize-HomeCaWorkspaceRoot
    $ws = Get-HomeCaWorkspaceDir
    $invPath = Join-Path $ws "inventory.json"
    $inv = Get-Content $invPath -Raw | ConvertFrom-Json

    $candidates = @($inv.items | Where-Object { ([string]::IsNullOrWhiteSpace($caSlug) -or $_.ca_id -eq $caSlug) -and $_.slug -eq $name -and $null -eq $_.replaced_by_serial })
    if ($candidates.Count -eq 0) {
        Stop-HomeCaWithError -ExitCode $Script:EXIT_INVALID_ARGS -Message "No renewable certificate record found for '$name'"
    }
    $prev = $candidates[-1]
    $targetDays = if ($days -gt 0) { $days } else { [int]$prev.days }

    $createArgs = @(
        "--ca", $prev.ca_id,
        "--name", $name,
        "--cn", $prev.common_name,
        "--san", ($prev.sans -join ","),
        "--profile", $prev.profile,
        "--days", $targetDays.ToString(),
        "--key-type", $prev.key_type,
        "--internal-replaces-serial", $prev.serial
    )

    $tmpKey = ""
    if ($reuseKey) {
        $origKey = Join-Path $ws $prev.key_path
        $tmpKey = "$origKey.reuse.tmp"
        Copy-Item -Path $origKey -Destination $tmpKey -Force
        $createArgs += @("--internal-reuse-key", $tmpKey)
    }
    if ($fullChain -or $prev.fullchain_path) { $createArgs += "--full-chain" }
    if ($includeRoot) { $createArgs += "--include-root" }
    if ($pkcs12 -or $prev.pkcs12_path) { $createArgs += @("--pkcs12", "--pkcs12-pass", $pkcs12Pass) }

    New-HomeCaCertificate -RemainingArgs $createArgs
    if ($tmpKey -and (Test-Path $tmpKey)) {
        Remove-Item -Path $tmpKey -Force
    }

    $invAfter = Get-Content $invPath -Raw | ConvertFrom-Json
    $newCert = @($invAfter.items | Where-Object { $_.ca_id -eq $prev.ca_id -and $_.slug -eq $name })[-1]
    foreach ($item in $invAfter.items) {
        if ($item.cert_id -eq "$($prev.ca_id):$($prev.serial)") {
            $item.replaced_by_serial = $newCert.serial
        }
    }
    ($invAfter | ConvertTo-Json -Depth 10) | Set-Content -Path $invPath -Encoding UTF8

    if ($revokeOld) {
        Revoke-HomeCaCertificate -RemainingArgs @("--ca", $prev.ca_id, "--serial", $prev.serial, "--reason", "superseded")
    }

    Write-HomeCaAuditLog -Action "cert.renew" -CaId $prev.ca_id -Serial $newCert.serial -Subject $prev.subject -Outcome "success" -Details "Renewed '$name' (replaces $($prev.serial))"
}
