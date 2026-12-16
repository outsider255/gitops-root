<#
.SYNOPSIS
Creates (or verifies) the najtanszaplansza.pl ZITADEL instance on login.najtanszaplansza.pl.

.DESCRIPTION
Run in your own PowerShell window. Takes the system-bootstrap private key from the newest
zitadel-escrow-*.txt in $HOME (written by apps/zitadel/bootstrap-secrets.ps1) into a temp file
that is deleted afterwards, asks for the owner's name and email, generates the owner password
and shows it once. Then runs tools/ZitadelBootstrap for this one instance (Aurastream signs in
through the System instance, identity.stocznia.dev, so it gets no instance of its own).
Rerunning is safe: the tool reports "unchanged" for an existing instance and never deletes.
#>
[CmdletBinding()]
param(
    [string] $EscrowPath = (Get-ChildItem $HOME -Filter 'zitadel-escrow-*.txt' | Sort-Object LastWriteTime | Select-Object -Last 1).FullName,
    [string] $SystemUrl = 'https://identity.stocznia.dev',
    [string] $Domain = 'login.najtanszaplansza.pl'
)

$ErrorActionPreference = 'Stop'
if (-not $EscrowPath -or -not (Test-Path $EscrowPath)) { throw "No zitadel-escrow-*.txt in $HOME; pass -EscrowPath." }

$escrow = Get-Content -Raw $EscrowPath
$marker = '## system-bootstrap private key'
$at = $escrow.IndexOf($marker)
if ($at -lt 0) { throw "No '$marker' section in $EscrowPath." }
$pem = [regex]::Match($escrow.Substring($at), '-----BEGIN PRIVATE KEY-----[\s\S]*?-----END PRIVATE KEY-----').Value
if (-not $pem) { throw 'No PEM block under the system-bootstrap section.' }

$work = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
New-Item -ItemType Directory $work | Out-Null
try {
    $keyFile = Join-Path $work 'system.pem'
    Set-Content -Path $keyFile -Value $pem -NoNewline -Encoding ascii
    $config = Join-Path $work 'instances.json'
    @{ instances = @(@{
        key = 'najtanszaplansza'; name = 'najtanszaplansza'; firstOrganization = 'najtanszaplansza'
        defaultLanguage = 'pl'; domainEnvironmentVariable = 'ZITADEL_DOMAIN_NAJTANSZAPLANSZA'
        ownerEnvironmentPrefix = 'ZITADEL_OWNER_NAJTANSZAPLANSZA'
    }) } | ConvertTo-Json -Depth 4 | Set-Content -Path $config -Encoding utf8

    $email = Read-Host 'Owner email'
    $first = Read-Host 'Owner first name'
    $last = Read-Host 'Owner last name'
    if (-not ($email -and $first -and $last)) { throw 'Email, first and last name are required.' }

    # 24 chars from every class ZITADEL's default complexity policy asks for.
    $sets = 'ABCDEFGHJKLMNPQRSTUVWXYZ', 'abcdefghijkmnopqrstuvwxyz', '23456789', '!#%+-=?@_'
    $rng = [Security.Cryptography.RandomNumberGenerator]
    $chars = foreach ($i in 0..23) { $s = $sets[$i % 4]; $s[$rng::GetInt32($s.Length)] }
    $password = -join ($chars | Sort-Object { $rng::GetInt32([int]::MaxValue) })

    $env:ZITADEL_SYSTEM_URL = $SystemUrl
    $env:ZITADEL_SYSTEM_USER = 'system-bootstrap'
    $env:ZITADEL_SYSTEM_PRIVATE_KEY_FILE = $keyFile
    $env:ZITADEL_DOMAIN_NAJTANSZAPLANSZA = $Domain
    $env:ZITADEL_OWNER_NAJTANSZAPLANSZA_USERNAME = $email
    $env:ZITADEL_OWNER_NAJTANSZAPLANSZA_EMAIL = $email
    $env:ZITADEL_OWNER_NAJTANSZAPLANSZA_FIRST_NAME = $first
    $env:ZITADEL_OWNER_NAJTANSZAPLANSZA_LAST_NAME = $last
    $env:ZITADEL_OWNER_NAJTANSZAPLANSZA_PASSWORD = $password

    $project = Join-Path $PSScriptRoot 'ZitadelBootstrap.csproj'
    dotnet run --project $project -- --config $config
    if ($LASTEXITCODE -ne 0) { throw 'ZitadelBootstrap failed.' }

    Write-Host ''
    Write-Host "Owner sign-in at https://$Domain/ui/console : $email / $password" -ForegroundColor Yellow
    Write-Host 'Save it in your password manager now; it is shown once. (Ignore it if the line above says unchanged.)' -ForegroundColor Yellow
}
finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
    'ZITADEL_SYSTEM_PRIVATE_KEY_FILE', 'ZITADEL_OWNER_NAJTANSZAPLANSZA_PASSWORD' | ForEach-Object { Remove-Item "env:$_" -ErrorAction SilentlyContinue }
}
