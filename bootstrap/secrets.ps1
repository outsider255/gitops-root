<#
.SYNOPSIS
Creates the cluster Secrets the rebuild needs before the app-of-apps is applied. Idempotent.

.DESCRIPTION
Run in your own PowerShell window: it prompts. Existing Secrets are left untouched, so a rerun
only fills what is missing. Values go to the node over SSH stdin only: never as arguments,
never into a file on the node, never into git.

Generated here: najtanszaplansza-db, granko-db, city-events-secrets, grafana-admin, ZITADEL's
five (via apps/zitadel/bootstrap-secrets.ps1).
Asked for: ntfy topic(s), TypeSafe API key, R2 backup credentials (via the Planszomat script),
optional Apify token.
Not here, because they need a running ZITADEL: najtanszaplansza-identity, argocd-secret OIDC,
aurastream2-secrets.
#>
[CmdletBinding()]
param(
    [string] $SshTarget = 'kraken',
    [string] $PlanszomatRepo = 'E:\Projects\Planszomat'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function New-Password([int] $Length = 32) {
    # Letters and digits only: these land in connection strings, where ';' or quotes break parsing.
    $chars = [char[]]'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789'
    -join (1..$Length | ForEach-Object { $chars[[Security.Cryptography.RandomNumberGenerator]::GetInt32($chars.Length)] })
}

function Read-Hidden([string] $Prompt) {
    [Net.NetworkCredential]::new('', (Read-Host -AsSecureString $Prompt)).Password
}

function Test-Secret([string] $Namespace, [string] $Name) {
    ssh -o BatchMode=yes $SshTarget "sudo -n k3s kubectl -n $Namespace get secret $Name" *> $null
    $LASTEXITCODE -eq 0
}

function Set-Secret([string] $Namespace, [string] $Name, [System.Collections.IDictionary] $Data) {
    $lines = foreach ($k in $Data.Keys) {
        "  ${k}: $([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes([string]$Data[$k])))"
    }
    "apiVersion: v1`nkind: Secret`nmetadata:`n  name: $Name`n  namespace: $Namespace`ntype: Opaque`ndata:`n$($lines -join "`n")`n" |
        ssh -o BatchMode=yes $SshTarget 'sudo -n k3s kubectl apply -f -'
    if ($LASTEXITCODE -ne 0) { throw "Applying $Namespace/$Name failed." }
}

function Step([string] $Namespace, [string] $Name, [scriptblock] $Create) {
    if (Test-Secret $Namespace $Name) { Write-Host "exists   $Namespace/$Name"; return }
    & $Create
}

# Namespaces first: ArgoCD would create them, but the Secrets must exist before it syncs.
$namespaces = 'najtanszaplansza', 'granko', 'city-events', 'monitoring', 'zitadel', 'aurastream2'
($namespaces | ForEach-Object { "apiVersion: v1`nkind: Namespace`nmetadata:`n  name: $_" }) -join "`n---`n" |
    ssh -o BatchMode=yes $SshTarget 'sudo -n k3s kubectl apply -f -'
if ($LASTEXITCODE -ne 0) { throw 'Namespace apply failed.' }

# --- Generated --------------------------------------------------------------------------------
Step najtanszaplansza najtanszaplansza-db {
    $pw = New-Password
    Set-Secret najtanszaplansza najtanszaplansza-db ([ordered]@{
        POSTGRES_PASSWORD = $pw
        PLANSZOMAT_DB     = "Host=postgres;Port=5432;Username=najtanszaplansza;Password=$pw;Database=najtanszaplansza"
    })
}

Step granko granko-db {
    Set-Secret granko granko-db ([ordered]@{ POSTGRES_PASSWORD = (New-Password) })
}

Step monitoring grafana-admin {
    $pw = New-Password 24
    Set-Secret monitoring grafana-admin ([ordered]@{ 'admin-user' = 'admin'; 'admin-password' = $pw })
    Write-Host ''
    Write-Host "Grafana login: admin / $pw   <- save it in your password manager now; it is shown once." -ForegroundColor Yellow
    Write-Host ''
}

# --- ntfy ---------------------------------------------------------------------------------------
$needAlerts = -not (Test-Secret monitoring alertmanager-ntfy)
$needCity = -not (Test-Secret city-events city-events-secrets)
$alertTopic = $null
if ($needAlerts -or $needCity) {
    $alertTopic = Read-Hidden 'ntfy topic for cluster alerts (just the topic name, not the URL)'
    if (-not $alertTopic) { throw 'An ntfy topic is required.' }
}
if ($needAlerts) {
    & (Join-Path $root 'tools/alertmanager-ntfy/apply.ps1') -Topic $alertTopic -SshTarget $SshTarget
} else { Write-Host 'exists   monitoring/alertmanager-ntfy' }

Step city-events city-events-secrets {
    $cityTopic = Read-Hidden 'ntfy topic for city-events reports (Enter = same as alerts)'
    if (-not $cityTopic) { $cityTopic = $alertTopic }
    $pw = New-Password
    Set-Secret city-events city-events-secrets ([ordered]@{
        POSTGRES_PASSWORD     = $pw
        ConnectionStrings__Db = "Host=postgres;Database=city-events;Username=city-events;Password=$pw"
        EXTRACTOR_DB_PASSWORD = (New-Password)
        NTFY_URL              = "https://ntfy.sh/$cityTopic"
    })
}

Step city-events city-events-apify {
    $apify = Read-Hidden 'Apify API token for city-events (optional, Enter = skip; watcher then skips Facebook)'
    if ($apify) { Set-Secret city-events city-events-apify ([ordered]@{ token = $apify }) }
    else { Write-Host 'skipped  city-events/city-events-apify' }
}

# --- najtanszaplansza external keys -------------------------------------------------------------
Step najtanszaplansza najtanszaplansza-typesafe {
    $key = $null
    $envFile = Join-Path $PlanszomatRepo '.env.local'
    if (Test-Path $envFile) {
        foreach ($line in Get-Content $envFile) {
            if ($line -match '^\s*TYPESAFE_API_KEY\s*=\s*(.+?)\s*$') { $key = $Matches[1] }
        }
        if ($key) { Write-Host 'TypeSafe key taken from Planszomat .env.local' }
    }
    if (-not $key) { $key = Read-Hidden 'TypeSafe API key (Enter = skip; nightly catalogue job then fails)' }
    if ($key) { Set-Secret najtanszaplansza najtanszaplansza-typesafe ([ordered]@{ TYPESAFE_API_KEY = $key }) }
    else { Write-Host 'skipped  najtanszaplansza/najtanszaplansza-typesafe' }
}

# R2 backup credentials: the Planszomat script asks for them and is itself idempotent.
& (Join-Path $PlanszomatRepo 'scripts/bootstrap-backup-secret.ps1') -SshTarget $SshTarget

# --- ZITADEL ------------------------------------------------------------------------------------
# Its own script: creates the five Secrets, skips existing ones, writes an escrow file to $HOME.
& (Join-Path $root 'apps/zitadel/bootstrap-secrets.ps1') -SshTarget $SshTarget

Write-Host ''
Write-Host 'Done. Still to do after ZITADEL is up: najtanszaplansza-identity, argocd-secret OIDC, aurastream2-secrets.'
