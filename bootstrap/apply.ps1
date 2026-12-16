[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $SshTarget,
    [Parameter(Mandatory)][string] $AcmeEmail,
    # Off by default: the app-of-apps syncs gitops-root main, so apply it only once main holds the rebuild and the Secrets exist.
    [switch] $WithAppOfApps
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

# Install k3s (run once from a trusted operator workstation):
# Get-Content bootstrap/k3s-install.sh -Raw | ssh <host> "bash -s"

# Configure the bundled Traefik chart before cert-manager installs the issuer.
Get-Content (Join-Path $PSScriptRoot 'manifests/traefik-helmchartconfig.yaml') -Raw |
    ssh $SshTarget 'sudo -n k3s kubectl apply -f -'
if ($LASTEXITCODE -ne 0) { throw 'Traefik HelmChartConfig apply failed' }
Start-Sleep -Seconds 30

# Install pinned cert-manager CRDs and controllers. Verify the upstream version before run.
$certManagerVersion = 'v1.21.3' # checked 2026-12-16: supports Kubernetes 1.33-1.36
ssh $SshTarget "sudo -n k3s kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/$certManagerVersion/cert-manager.yaml"
if ($LASTEXITCODE -ne 0) { throw 'cert-manager installation failed' }
ssh $SshTarget 'sudo -n k3s kubectl -n cert-manager wait --for=condition=Available deployment --all --timeout=180s'
if ($LASTEXITCODE -ne 0) { throw 'cert-manager did not become ready' }

$issuer = Get-Content (Join-Path $PSScriptRoot 'manifests/clusterissuer.yaml') -Raw
$issuer = $issuer.Replace('REPLACE_WITH_ACME_EMAIL', $AcmeEmail)
$issuer | ssh $SshTarget 'sudo -n k3s kubectl apply -f -'
if ($LASTEXITCODE -ne 0) { throw 'ClusterIssuer apply failed' }
# Install upstream Argo CD into its namespace. Verify the stable v3 pin before run.
$argocdVersion = 'v3.6.7' # checked 2026-12-16: tested on Kubernetes 1.34-1.37
ssh $SshTarget "sudo -n k3s kubectl create namespace argocd --dry-run=client -o yaml | sudo -n k3s kubectl apply -f -"
if ($LASTEXITCODE -ne 0) { throw 'argocd namespace creation failed' }
ssh $SshTarget "sudo -n k3s kubectl apply -n argocd --server-side --force-conflicts -f https://raw.githubusercontent.com/argoproj/argo-cd/$argocdVersion/manifests/install.yaml"
if ($LASTEXITCODE -ne 0) { throw 'Argo CD install failed' }
ssh $SshTarget 'sudo -n k3s kubectl -n argocd wait --for=condition=Available deployment --all --timeout=300s'
if ($LASTEXITCODE -ne 0) { throw 'Argo CD did not become ready' }

if (-not $WithAppOfApps) { Write-Host 'Argo CD ready; app-of-apps not applied (pass -WithAppOfApps).'; return }
Get-Content (Join-Path $root 'clusters/prod/_bootstrap.yaml') -Raw |
    ssh $SshTarget 'sudo -n k3s kubectl apply -f -'
if ($LASTEXITCODE -ne 0) { throw 'app-of-apps apply failed' }
