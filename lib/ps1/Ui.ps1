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
            "Manage Offline Root CA & Hardware Tokens",
            "Create Intermediate Signing CA",
            "Export Intermediate CA for External Issuer / cert-manager",
            "Issue Leaf Certificate",
            "Export Full Certificate Chain",
            "Install Windows Trust / Publish to AD / Generate Java Keystore",
            "View Certificate Inventory & Renewal Status",
            "Renew an Existing Certificate",
            "Launch Web Application & API Server (serve)",
            "Exit"
        )
        switch ($choice) {
            "Initialize Root CA" {
                $cn = Read-HomeCaInput -PromptText "Root CA Common Name" -DefaultValue "HomeCA Root Authority"
                $org = Read-HomeCaInput -PromptText "Organization" -DefaultValue "HomeCA"
                $country = Read-HomeCaInput -PromptText "Country" -DefaultValue "US"
                Initialize-HomeCaRoot -RemainingArgs @("--cn", $cn, "--org", $org, "--country", $country, "--no-encrypt")
            }
            "Manage Offline Root CA & Hardware Tokens" {
                $hwOp = Select-HomeCaOption -Header "Select Offline Root CA / Hardware Action" -Options @(
                    "Check YubiKey / Smart Card Host Readiness",
                    "Offload Root CA Key to External Storage",
                    "Restore Root CA Key from External Storage",
                    "Import Root CA Key onto YubiKey / Smart Card"
                )
                switch ($hwOp) {
                    "Check YubiKey / Smart Card Host Readiness" { Test-HomeCaHardware -RemainingArgs @("--provider", "auto") }
                    "Offload Root CA Key to External Storage" {
                        $toDir = Read-HomeCaInput -PromptText "Target Offline Storage Directory" -DefaultValue "./offline-root"
                        Invoke-HomeCaRootOffload -RemainingArgs @("--to", $toDir, "--force")
                    }
                    "Restore Root CA Key from External Storage" {
                        $fromDir = Read-HomeCaInput -PromptText "Source Offline Directory" -DefaultValue ""
                        if ($fromDir) { Restore-HomeCaRootKey -RemainingArgs @("--from", $fromDir) } else { Restore-HomeCaRootKey -RemainingArgs @() }
                    }
                    "Import Root CA Key onto YubiKey / Smart Card" {
                        $prov = Select-HomeCaOption -Header "Provider" -Options @("yubikey", "smartcard")
                        $slot = Read-HomeCaInput -PromptText "Slot" -DefaultValue "9c"
                        Import-HomeCaRootToHardware -RemainingArgs @("--provider", $prov, "--slot", $slot)
                    }
                }
            }
            "Create Intermediate Signing CA" {
                $name = Read-HomeCaInput -PromptText "Intermediate CA Slug" -DefaultValue "int-homelab"
                $cn = Read-HomeCaInput -PromptText "Intermediate CA Common Name" -DefaultValue "HomeCA $name Authority"
                $parent = Read-HomeCaInput -PromptText "Parent ('root' or upstream intermediate slug)" -DefaultValue "root"
                $pathlen = Read-HomeCaInput -PromptText "Pathlen (0 for leaf-only, >=1 for series parent)" -DefaultValue "0"
                Initialize-HomeCaIntermediate -RemainingArgs @("--name", $name, "--cn", $cn, "--parent", $parent, "--pathlen", $pathlen, "--no-encrypt")
            }
            "Export Intermediate CA for External Issuer / cert-manager" {
                $name = Read-HomeCaInput -PromptText "Intermediate CA Slug" -DefaultValue "int-homelab"
                $outDir = Read-HomeCaInput -PromptText "Export Output Directory" -DefaultValue "./export-$name"
                $cmChoice = Select-HomeCaOption -Header "Export Mode" -Options @("Bundle + cert-manager ClusterIssuer", "Bundle + cert-manager Issuer", "Bundle Only")
                if ($cmChoice -eq "Bundle + cert-manager ClusterIssuer") {
                    Export-HomeCaIntermediate -RemainingArgs @("--name", $name, "--out-dir", $outDir, "--cert-manager", "--issuer-kind", "ClusterIssuer", "--force")
                } elseif ($cmChoice -eq "Bundle + cert-manager Issuer") {
                    $ns = Read-HomeCaInput -PromptText "Kubernetes Namespace" -DefaultValue "default"
                    Export-HomeCaIntermediate -RemainingArgs @("--name", $name, "--out-dir", $outDir, "--cert-manager", "--issuer-kind", "Issuer", "--namespace", $ns, "--force")
                } else {
                    Export-HomeCaIntermediate -RemainingArgs @("--name", $name, "--out-dir", $outDir, "--force")
                }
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
            "Install Windows Trust / Publish to AD / Generate Java Keystore" {
                $trustOp = Select-HomeCaOption -Header "Select Trust / AD / Keystore Action" -Options @(
                    "Import CA Certificates into Windows Certificate Store",
                    "Push CA Certificates to Active Directory Domain Controller",
                    "Generate Java Truststore / Keystore"
                )
                switch ($trustOp) {
                    "Import CA Certificates into Windows Certificate Store" {
                        $scope = Select-HomeCaOption -Header "Certificate Store Scope" -Options @("LocalMachine", "CurrentUser")
                        Install-HomeCaWindowsTrust -RemainingArgs @("--scope", $scope)
                    }
                    "Push CA Certificates to Active Directory Domain Controller" {
                        $dc = Read-HomeCaInput -PromptText "Domain Controller FQDN (blank for local domain)" -DefaultValue ""
                        if ($dc) {
                            Publish-HomeCaActiveDirectory -RemainingArgs @("--dc", $dc, "--ntauth")
                        } else {
                            Publish-HomeCaActiveDirectory -RemainingArgs @("--ntauth")
                        }
                    }
                    "Generate Java Truststore / Keystore" {
                        $out = Read-HomeCaInput -PromptText "Output Keystore File" -DefaultValue "./homeca-truststore.p12"
                        $pass = Read-HomeCaInput -PromptText "Keystore Password (>= 6 chars)" -DefaultValue "changeit"
                        New-HomeCaJavaKeystore -RemainingArgs @("--out", $out, "--storepass", $pass, "--force")
                    }
                }
            }
            "View Certificate Inventory & Renewal Status" {
                Get-HomeCaRenewalStatus -RemainingArgs @("--expiring-within", "30")
            }
            "Renew an Existing Certificate" {
                $ca = Read-HomeCaInput -PromptText "Issuing Intermediate CA Slug" -DefaultValue "int-homelab"
                $name = Read-HomeCaInput -PromptText "Certificate Name" -DefaultValue "service.home.arpa"
                Invoke-HomeCaCertificateRenewal -RemainingArgs @("--ca", $ca, "--name", $name, "--full-chain")
            }
            "Launch Web Application & API Server (serve)" {
                $bindHost = Read-HomeCaInput -PromptText "Bind Host" -DefaultValue "127.0.0.1"
                $bindPort = Read-HomeCaInput -PromptText "Bind Port" -DefaultValue "8080"
                $repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
                & python3 (Join-Path $repoRoot "lib/web/server.py") --dir (Get-HomeCaWorkspaceDir) --homeca-bin (Join-Path $repoRoot "bin/homeca") --host $bindHost --port $bindPort
            }
            "Exit" { return }
            default { return }
        }
    }
}
