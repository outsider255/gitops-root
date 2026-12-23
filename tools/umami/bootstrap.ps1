<#
.SYNOPSIS
First run of Umami: creates its Secret, registers najtanszaplansza.pl and replaces the default
admin password. Safe to run again.

.DESCRIPTION
Run it in your own PowerShell window after the umami Application has synced, and before creating
the DNS record: until this finishes, the panel accepts Umami's public default login.

Passwords are generated here and travel over SSH stdin only: never as arguments, never into a
file on the node, never into git. The admin password goes to one local file for the password manager.

.EXAMPLE
  pwsh tools/umami/bootstrap.ps1
#>
[CmdletBinding()]
param(
    [string] $SshTarget = 'kraken',
    [string] $EscrowPath = (Join-Path $HOME ('umami-escrow-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date)))
)

$ErrorActionPreference = 'Stop'
$OutputEncoding = [Text.UTF8Encoding]::new($false)

# Also written in Planszomat web/src/lib/public/analytics.ts. Not a secret: every visitor's browser sends it.
$WebsiteId = 'c878555c-7356-4dca-927f-eddef17e078e'

function New-RandomString([int] $Length, [string] $Alphabet) {
    $chars = $Alphabet.ToCharArray()
    -join (1..$Length | ForEach-Object { $chars[[Security.Cryptography.RandomNumberGenerator]::GetInt32($chars.Length)] })
}
# Letters and digits only: the database password lands inside a connection URL.
$Alphanumeric = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'

function Invoke-Cluster([string] $Arguments) {
    # $input must stay unread when nothing is piped in, or ssh would wait for it.
    if ($MyInvocation.ExpectingInput) { $input | ssh -o BatchMode=yes $SshTarget "sudo -n k3s kubectl $Arguments" }
    else { ssh -n -o BatchMode=yes $SshTarget "sudo -n k3s kubectl $Arguments" }
}

Invoke-Cluster 'get namespace umami' *> $null
if ($LASTEXITCODE -ne 0) { throw 'Namespace umami is not there yet: merge the gitops-root PR and let ArgoCD sync first.' }

Invoke-Cluster '-n umami get secret umami' *> $null
if ($LASTEXITCODE -eq 0) { Write-Host '= Secret umami/umami exists, unchanged' }
else {
    $values = [ordered]@{
        POSTGRES_PASSWORD         = New-RandomString 32 $Alphanumeric
        APP_SECRET                = New-RandomString 64 $Alphanumeric
        TWO_FACTOR_ENCRYPTION_KEY = New-RandomString 64 '0123456789abcdef'
    }
    $lines = foreach ($key in $values.Keys) { "  ${key}: $([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($values[$key])))" }
    # create, not apply: a new database password would not match the one already in the volume.
    "apiVersion: v1`nkind: Secret`nmetadata:`n  name: umami`n  namespace: umami`ntype: Opaque`ndata:`n$($lines -join "`n")`n" |
        Invoke-Cluster 'create -f -' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Creating Secret umami/umami failed.' }
    Write-Host '+ Secret umami/umami created' -ForegroundColor Green
}

Write-Host 'Waiting for Umami to start (up to 10 minutes)...'
Invoke-Cluster '-n umami rollout status deployment/umami --timeout=600s'
if ($LASTEXITCODE -ne 0) { throw 'Umami did not start. Check: sudo -n k3s kubectl -n umami get pods' }

$password = New-RandomString 28 $Alphanumeric
# Saved before the change, so a dropped connection cannot leave a password nobody knows.
"Umami admin, https://umami.stocznia.dev`nuser: admin`npassword: $password`n`nMove it to the password manager, then delete this file.`n" |
    Set-Content -Path $EscrowPath -Encoding utf8 -NoNewline

# Runs inside the pod. The password change comes last: if anything before it fails, running the
# script again still finds the default login.
$setup = @'
const api = (path, body, token) => fetch('http://localhost:3000/api' + path, {
  method: 'POST',
  headers: { 'content-type': 'application/json', ...(token && { authorization: 'Bearer ' + token }) },
  body: JSON.stringify(body)
});
(async () => {
  const login = await api('/auth/login', { username: 'admin', password: 'umami' });
  if (login.status === 401) return console.log('ALREADY');
  if (!login.ok) throw new Error('login ' + login.status);
  const { token } = await login.json();
  const site = await api('/websites', { id: '__ID__', name: 'najtanszaplansza.pl', domain: 'najtanszaplansza.pl' }, token);
  if (!site.ok && !(await site.text()).includes('already in use')) throw new Error('website ' + site.status);
  const changed = await api('/me/password', { currentPassword: 'umami', newPassword: '__PASSWORD__' }, token);
  if (!changed.ok) throw new Error('password ' + changed.status);
  console.log('DONE');
})().catch((error) => { console.error(String(error)); process.exitCode = 1; });
'@.Replace('__ID__', $WebsiteId).Replace('__PASSWORD__', $password)
$result = $setup | Invoke-Cluster '-n umami exec -i deployment/umami -c umami -- node -'

if ($LASTEXITCODE -eq 0 -and $result -contains 'DONE') {
    Write-Host '+ najtanszaplansza.pl registered, default password replaced' -ForegroundColor Green
    Write-Host "The admin password is in $EscrowPath. Move it to the password manager and delete the file." -ForegroundColor Yellow
}
elseif ($LASTEXITCODE -eq 0 -and $result -contains 'ALREADY') {
    Remove-Item $EscrowPath
    Write-Host '= The default password no longer works, nothing changed'
}
else { throw "Setup inside the pod failed: $result. The default login may still work; run this script again." }

$policy = Invoke-Cluster '-n kube-system get service traefik -o jsonpath={.spec.externalTrafficPolicy}'
if ($policy -ne 'Local') {
    Write-Host "Traefik's externalTrafficPolicy is '$policy': it may hide visitors' addresses, and then Umami merges different people into one. See apps/umami/README.md, 'Visitor addresses'." -ForegroundColor Yellow
}
