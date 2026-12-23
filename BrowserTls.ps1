# SMB Share Manager | BrowserTls.ps1
# Author: Najam Khalil
# Configure HTTPS certificates and listener bindings.

$script:WebTlsAppId = '{A1D6CF10-1B49-4FC0-AB1B-126D049F90C7}'
$script:WebTlsState = Join-Path $script:WebConfigDirectory 'https.json'

function Initialize-BrowserTls {
    Initialize-BrowserConfigDirectory
    $state = $null
    if (Test-Path -LiteralPath $script:WebTlsState) {
        $state = Get-Content -LiteralPath $script:WebTlsState -Raw | ConvertFrom-Json
    }
    $binding = & "$env:SystemRoot\System32\netsh.exe" http show sslcert "ipport=0.0.0.0:$script:WebPort" 2>&1
    $hasBinding = $LASTEXITCODE -eq 0
    if ($hasBinding -and ($binding -join ' ') -notmatch [regex]::Escape($script:WebTlsAppId.Trim('{}'))) {
        throw "HTTPS port $script:WebPort is already configured for another application."
    }
    $certificate = $null
    if ($state -and $state.Thumbprint -match '^[A-Fa-f0-9]{40}$') {
        $certificate = Get-Item "Cert:\LocalMachine\My\$($state.Thumbprint)" -ErrorAction SilentlyContinue
    }
    if ($certificate -and $certificate.NotAfter -le (Get-Date).AddDays(1)) { $certificate = $null }
    if (-not $certificate) {
        $addresses = @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
            $_.IPAddress -notmatch '^(127\.|169\.254\.)'
        } | Select-Object -ExpandProperty IPAddress -Unique)
        $san = "DNS=$env:COMPUTERNAME&DNS=localhost&IPAddress=127.0.0.1"
        foreach ($ip in $addresses) { $san += "&IPAddress=$ip" }
        $certificate = New-SelfSignedCertificate -Type SSLServerAuthentication `
            -Subject "CN=$env:COMPUTERNAME" -FriendlyName 'SMB Share Manager HTTPS' `
            -CertStoreLocation 'Cert:\LocalMachine\My' -KeyAlgorithm RSA -KeyLength 2048 `
            -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddYears(2) `
            -TextExtension @("2.5.29.17={text}$san")
        @{ Thumbprint = $certificate.Thumbprint; Port = $script:WebPort } |
            ConvertTo-Json | Set-Content -LiteralPath $script:WebTlsState -Encoding UTF8
    }
    $correctBinding = $hasBinding -and
        ($binding -join ' ') -match [regex]::Escape($certificate.Thumbprint)
    if (-not $correctBinding) {
        if ($hasBinding) {
            $null = & "$env:SystemRoot\System32\netsh.exe" http delete sslcert "ipport=0.0.0.0:$script:WebPort" 2>&1
            if ($LASTEXITCODE -ne 0) { throw 'Could not replace the app HTTPS certificate binding.' }
        }
        $output = & "$env:SystemRoot\System32\netsh.exe" http add sslcert `
            "ipport=0.0.0.0:$script:WebPort" "certhash=$($certificate.Thumbprint)" `
            "appid=$script:WebTlsAppId" 'certstorename=MY' 2>&1
        if ($LASTEXITCODE -ne 0) { throw "Could not configure HTTPS. $($output -join ' ')" }
    }
    return $certificate
}

function Export-BrowserCertificate {
    $certificate = Initialize-BrowserTls
    $save = New-Object Windows.Forms.SaveFileDialog
    $save.Filter = 'Public certificate (*.cer)|*.cer'
    $save.FileName = 'SMB-Share-Manager-HTTPS.cer'
    try {
        if ($save.ShowDialog($form) -eq 'OK') {
            Export-Certificate -Cert $certificate -FilePath $save.FileName -Force | Out-Null
            [Windows.Forms.MessageBox]::Show($form,
                "Public certificate exported. Install it as a trusted certificate on your own client devices before entering Windows credentials.`r`n`r`nSHA-256 fingerprint:`r`n$((Get-FileHash -LiteralPath $save.FileName -Algorithm SHA256).Hash)",
                'HTTPS certificate') | Out-Null
        }
    } finally { $save.Dispose() }
}
