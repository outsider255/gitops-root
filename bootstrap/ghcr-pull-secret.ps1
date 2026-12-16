[CmdletBinding()]
param(
    [string] $SshTarget = 'kraken',
    [string] $User = 'outsider255',
    [string[]] $Namespaces = @('najtanszaplansza', 'aurastream2', 'granko', 'city-events')
)

# Writes Secret ghcr-pull (kubernetes.io/dockerconfigjson) into every namespace that pulls
# private GHCR images. Asks for a classic PAT with read:packages; the value goes over SSH
# stdin only, never into a file, argument or git. Idempotent: rerun after rotating the token.

$ErrorActionPreference = 'Stop'
$secure = Read-Host "GHCR token for $User (classic PAT, read:packages)" -AsSecureString
$token = [Net.NetworkCredential]::new('', $secure).Password
if ([string]::IsNullOrWhiteSpace($token)) { throw 'Empty token.' }

# Check the token against GHCR before touching the cluster.
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${User}:$token"))
$images = 'najtanszaplansza-api', 'najtanszaplansza-cli', 'aurastream2-api', 'granko-api', 'city-events-web'
$ok = 0
foreach ($image in $images) {
    try {
        $t = (Invoke-RestMethod -Uri "https://ghcr.io/token?scope=repository:${User}/${image}:pull" -Headers @{ Authorization = "Basic $basic" }).token
        $tags = (Invoke-RestMethod -Uri "https://ghcr.io/v2/${User}/${image}/tags/list?n=1000" -Headers @{ Authorization = "Bearer $t" }).tags
        Write-Host "OK      ghcr.io/$User/$image ($($tags.Count) tags)"; $ok++
    } catch {
        Write-Host "MISSING ghcr.io/$User/$image ($($_.Exception.Message))"
    }
}
if ($ok -eq 0) { throw 'Token cannot read any image: wrong token or missing read:packages.' }

$config = @{ auths = @{ 'ghcr.io' = @{ username = $User; auth = $basic } } } | ConvertTo-Json -Compress -Depth 5
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($config))
$docs = foreach ($ns in $Namespaces) {
@"
apiVersion: v1
kind: Namespace
metadata:
  name: $ns
---
apiVersion: v1
kind: Secret
metadata:
  name: ghcr-pull
  namespace: $ns
type: kubernetes.io/dockerconfigjson
data:
  .dockerconfigjson: $b64
"@
}
($docs -join "`n---`n") | ssh $SshTarget 'sudo -n k3s kubectl apply -f -'
if ($LASTEXITCODE -ne 0) { throw 'Secret apply failed.' }
