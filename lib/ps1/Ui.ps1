# Interactive Terminal User Interface (TUI) adapter for HomeCA (PowerShell)
$ErrorActionPreference = "Stop"

function Test-HomeCaGum {
    if ($env:HOMECA_NO_GUM -eq "1") { return $false }
    $gumCmd = Get-Command gum -ErrorAction SilentlyContinue
    return ($null -ne $gumCmd -and -not [Console]::IsInputRedirected)
}

function Read-HomeCaInput {
    param([string]$PromptText, [string]$DefaultValue = "")
    if (Test-HomeCaGum) {
        $val = & gum input --header $PromptText --value $DefaultValue
        if ([string]::IsNullOrWhiteSpace($val)) { return $DefaultValue }
        return $val
    }
    $display = if ($DefaultValue) { "$PromptText [$DefaultValue]" } else { $PromptText }
    $val = Read-Host $display
    if ([string]::IsNullOrWhiteSpace($val)) { return $DefaultValue }
    return $val
}

function Select-HomeCaOption {
    param([string]$Header, [string[]]$Options)
    if (Test-HomeCaGum) {
        return (& gum choose --header $Header @Options)
    }
    Write-Host "`n$Header`:"
    for ($i = 0; $i -lt $Options.Count; $i++) {
        Write-Host ("  {0}) {1}" -f ($i + 1), $Options[$i])
    }
    $sel = Read-Host ("Select [1-{0}]" -f $Options.Count)
    $idx = 1
    if ([int]::TryParse($sel, [ref]$idx)) {
        if ($idx -ge 1 -and $idx -le $Options.Count) {
            return $Options[$idx - 1]
        }
    }
    return $Options[0]
}

function Start-HomeCaTui {
    while ($true) {
        Write-Host "`n=================================================="
        Write-Host "  HomeCA - Certificate Authority & Lifecycle Manager"
        Write-Host "=================================================="
        $choice = Select-HomeCaOption -Header "Choose an operation" -Options @(
            "Initialize Root CA",
            "Create Intermediate Signing CA",
            "Issue Leaf Certificate",
            "Export Full Certificate Chain",
            "View Certificate Inventory & Renewal Status",
            "Renew an Existing Certificate",
            "Exit"
        )
        switch ($choice) {
            "Initialize Root CA" {
                $cn = Read-HomeCaInput -PromptText "Root CA Common Name" -DefaultValue "HomeCA Root Authority"
                $org = Read-HomeCaInput -PromptText "Organization" -DefaultValue "HomeCA"
                $country = Read-HomeCaInput -PromptText "Country" -DefaultValue "US"
                Initialize-HomeCaRoot -RemainingArgs @("--cn", $cn, "--org", $org, "--country", $country, "--no-encrypt")
            }
            "Create Intermediate Signing CA" {
                $name = Read-HomeCaInput -PromptText "Intermediate CA Slug" -DefaultValue "int-homelab"
                $cn = Read-HomeCaInput -PromptText "Intermediate CA Common Name" -DefaultValue "HomeCA $name Authority"
                $parent = Read-HomeCaInput -PromptText "Parent ('root' or upstream intermediate slug)" -DefaultValue "root"
                $pathlen = Read-HomeCaInput -PromptText "Pathlen (0 for leaf-only, >=1 for series parent)" -DefaultValue "0"
                Initialize-HomeCaIntermediate -RemainingArgs @("--name", $name, "--cn", $cn, "--parent", $parent, "--pathlen", $pathlen, "--no-encrypt")
            }
            "Issue Leaf Certificate" {
                $ca = Read-HomeCaInput -PromptText "Issuing Intermediate CA Slug" -DefaultValue "int-homelab"
                $cn = Read-HomeCaInput -PromptText "Certificate Common Name" -DefaultValue "service.home.arpa"
                $sans = Read-HomeCaInput -PromptText "SANs (comma-separated DNS:x,IP:y)" -DefaultValue "DNS:$cn"
                New-HomeCaCertificate -RemainingArgs @("--ca", $ca, "--cn", $cn, "--san", $sans, "--full-chain")
            }
            "Export Full Certificate Chain" {
                $ca = Read-HomeCaInput -PromptText "Issuing Intermediate CA Slug" -DefaultValue "int-homelab"
                $name = Read-HomeCaInput -PromptText "Certificate Name" -DefaultValue "service.home.arpa"
                Export-HomeCaCertificateChain -RemainingArgs @("--ca", $ca, "--name", $name, "--include-root")
            }
            "View Certificate Inventory & Renewal Status" {
                Get-HomeCaRenewalStatus -RemainingArgs @("--expiring-within", "30")
            }
            "Renew an Existing Certificate" {
                $ca = Read-HomeCaInput -PromptText "Issuing Intermediate CA Slug" -DefaultValue "int-homelab"
                $name = Read-HomeCaInput -PromptText "Certificate Name" -DefaultValue "service.home.arpa"
                Invoke-HomeCaCertificateRenewal -RemainingArgs @("--ca", $ca, "--name", $name, "--full-chain")
            }
            "Exit" { return }
            default { return }
        }
    }
}
