[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)][string] $NewIp,
    [string[]] $Hostnames = @(
        'api.najtanszaplansza.pl', 'login.najtanszaplansza.pl',
        'identity.stocznia.dev', 'argocd.stocznia.dev', 'grafana.stocznia.dev',
        'aurastream.stocznia.dev', 'cowewro.stocznia.dev', 'api.granko.party'
    ),
    [switch] $Preview
)

$ErrorActionPreference = 'Stop'
$token = $env:CLOUDFLARE_API_TOKEN
if ([string]::IsNullOrWhiteSpace($token)) { throw 'Set CLOUDFLARE_API_TOKEN in the environment.' }
if ($NewIp -notmatch '^(?:\d{1,3}\.){3}\d{1,3}$') { throw 'NewIp must be an IPv4 address.' }

$zones = @('najtanszaplansza.pl', 'stocznia.dev', 'granko.party')
$headers = @{ Authorization = "Bearer $token"; 'Content-Type' = 'application/json' }
$zoneIds = @{}
foreach ($zone in $zones) {
    $response = Invoke-RestMethod -Method Get -Uri "https://api.cloudflare.com/client/v4/zones?name=$zone" -Headers $headers
    if (-not $response.success -or $response.result.Count -ne 1) { throw "Could not resolve Cloudflare zone $zone" }
    $zoneIds[$zone] = $response.result[0].id
}

foreach ($hostname in $Hostnames) {
    $zone = $zones | Where-Object { $hostname -eq $_ -or $hostname.EndsWith(".$_") } | Sort-Object Length -Descending | Select-Object -First 1
    if (-not $zone) { throw "No configured zone matches $hostname" }
    $zoneId = $zoneIds[$zone]
    $query = [uri]::EscapeDataString($hostname)
    $response = Invoke-RestMethod -Method Get -Uri "https://api.cloudflare.com/client/v4/zones/$zoneId/dns_records?type=A&name=$query" -Headers $headers
    if (-not $response.success -or $response.result.Count -ne 1) { throw "Expected one A record for $hostname" }
    $record = $response.result[0]
    $body = @{ type = 'A'; name = $hostname; content = $NewIp; ttl = 1; proxied = $false } | ConvertTo-Json -Compress
    $description = "$hostname $($record.content) -> $NewIp, DNS only"
    if ($Preview) { Write-Host "PREVIEW $description"; continue }
    if ($PSCmdlet.ShouldProcess($hostname, "Update Cloudflare A record to $NewIp")) {
        $updated = Invoke-RestMethod -Method Put -Uri "https://api.cloudflare.com/client/v4/zones/$zoneId/dns_records/$($record.id)" -Headers $headers -Body $body
        if (-not $updated.success) { throw "Cloudflare update failed for $hostname" }
        Write-Host "UPDATED $description"
    }
}
