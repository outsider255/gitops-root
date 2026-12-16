# Fresh cluster rebuild

Run from a trusted PowerShell 7 workstation. The former OVH node and all cluster state were deleted on 2026-12-09; provision a new Ubuntu 26.04 server first. `kraken` should resolve to its new address before using scripts below. This runbook contains no credentials.

## Ordered setup

1. **Prepare the host.** Configure SSH alias `kraken` for the new Ubuntu account. Check the provider firewall and ensure ports 22, 80 and 443 are reachable.
1a. **AppArmor profile for containerd (Ubuntu 26.04).** Kernels >= 7.0.0-42 deny every signal inside k3s containers (Postgres hangs in `gosu`). Before k3s, install the patched profile: `scp bootstrap/apparmor/cri-containerd.apparmor.d kraken:/tmp/ ; ssh kraken 'sudo -n install -m 0644 /tmp/cri-containerd.apparmor.d /etc/apparmor.d/ && sudo -n apparmor_parser -r /etc/apparmor.d/cri-containerd.apparmor.d'`. AppArmor stays enforcing; see the file header. Drop it once k3s ships containerd with PR #14487.
2. **Install k3s and host firewall.** `bootstrap/k3s-install.sh` is intended to be streamed with `Get-Content bootstrap/k3s-install.sh -Raw | ssh kraken "bash -s"`. It installs the pinned k3s version and configures UFW. The k3s pin is dated; recheck it if the date is old.
3. **Configure Traefik.** `bootstrap/apply.ps1 -SshTarget kraken -AcmeEmail $env:ACME_EMAIL` applies the Traefik HelmChartConfig before Argo CD is installed. It exposes only web (80) and websecure (443); HTTPS redirect remains per route.
4. **Install cert-manager and issuer.** The same script applies the pinned upstream static manifest URL (pin dated in `apply.ps1`), waits for controllers, and applies `bootstrap/manifests/clusterissuer.yaml`. The ClusterIssuer uses ACME HTTP-01 with ingress class `traefik`; email comes from `-AcmeEmail`.
5. **Install Argo CD.** `bootstrap/apply.ps1` applies the pinned upstream Argo CD v3 manifest (server-side apply; pin dated in `apply.ps1`), waits for it, then applies `clusters/prod/_bootstrap.yaml`. Keep `_bootstrap.yaml` staged until required Secrets exist. Follow `apps/zitadel/README.md` to stage and enable the ZITADEL child Application. Create `argocd/argocd-secret` with key `oidc.zitadel.clientSecret` before `apps/argocd` syncs.
6. **Create bootstrap Secrets.** `pwsh bootstrap/ghcr-pull-secret.ps1`, then `pwsh bootstrap/secrets.ps1` (prompts; idempotent) cover everything below except the three that need a running ZITADEL. Before enabling the app-of-apps, create namespaces and required Secrets below. For ZITADEL, follow `apps/zitadel/README.md` to stage the child Application manually, create its namespace and Secrets, then enable it. `ghcr-pull` is needed in `najtanszaplansza`, `aurastream2` and `granko`, which pull private GHCR images.
7. **Node IP in ZITADEL egress policy.** `apps/zitadel/network-policy.yaml` lists the node IP `51.75.146.42/32` in three `except` entries; change them if the server IP ever changes.
8. **Update DNS.** Set `CLOUDFLARE_API_TOKEN` in the operator environment and run `pwsh bootstrap/dns-update.ps1 -NewIp <new-ip> -Preview` to inspect. Then rerun without `-Preview` to update the default A records. The script resolves zones by hostname suffix and sets `proxied=false`.


| Namespace | Secret | Keys | Creator / source |
|---|---|---|---|
| `najtanszaplansza` | `ghcr-pull` | `.dockerconfigjson` | `pwsh bootstrap/ghcr-pull-secret.ps1` (all four namespaces at once) |
| `najtanszaplansza` | `najtanszaplansza-db` | `POSTGRES_PASSWORD`, `PLANSZOMAT_DB` | Operator supplies DB password and connection string; no creator script is tracked here |
| `najtanszaplansza` | `najtanszaplansza-api-tls` | `tls.crt`, `tls.key` | cert-manager from `api.najtanszaplansza.pl` Ingress and ClusterIssuer |
| `najtanszaplansza` | `najtanszaplansza-rclone` | ConfigMap, not a Secret | Created by `apps/najtanszaplansza/backup-cronjob.yaml` |
| `najtanszaplansza` | `najtanszaplansza-identity` | `ZITADEL_ISSUER`, `OIDC_AUDIENCE`, `ZITADEL_ROLE_CLAIM` | `pwsh tools/najtanszaplansza-identity/bootstrap-secret.ps1 -Audience <client-or-project-id>` |
| `najtanszaplansza` | `najtanszaplansza-typesafe` | `TYPESAFE_API_KEY` | Operator TypeSafe account; create out of band |
| `najtanszaplansza` | `najtanszaplansza-backup` | R2 endpoint and access credentials | Application repo backup-secret script; obtain token in Cloudflare |
| `zitadel` | `zitadel-db` | `POSTGRES_PASSWORD`, `ZITADEL_PASSWORD` | `pwsh apps/zitadel/bootstrap-secrets.ps1` |
| `zitadel` | `zitadel-masterkey` | `masterkey` | `pwsh apps/zitadel/bootstrap-secrets.ps1` |
| `zitadel` | `zitadel-runtime-config` | `config-yaml` | `pwsh apps/zitadel/bootstrap-secrets.ps1` |
| `zitadel` | `zitadel-login-service-key` | `tls.crt`, `tls.key` | `pwsh apps/zitadel/bootstrap-secrets.ps1` |
| `zitadel` | `zitadel-system-api-public` | `system-user.pub` | `pwsh apps/zitadel/bootstrap-secrets.ps1` |
| `aurastream2` | `ghcr-pull` | `.dockerconfigjson` | `pwsh bootstrap/ghcr-pull-secret.ps1` (all four namespaces at once) |
| `aurastream2` | `aurastream2-secrets` | See `apps/aurastream2/README.md` | App-specific instructions in README |
| `granko` | `ghcr-pull` | `.dockerconfigjson` | `pwsh bootstrap/ghcr-pull-secret.ps1` (all four namespaces at once) |
| `granko` | `granko-db` | `POSTGRES_PASSWORD` | Operator; used by Postgres and API |
| `monitoring` | `grafana-admin` | `admin-user`, `admin-password` | Operator-generated credentials |
| `argocd` | `argocd-secret` | `oidc.zitadel.clientSecret` | ZITADEL Argo CD OIDC client; enter out of band |
| `monitoring` | `alertmanager-ntfy` | `url` | Operator notification URL, see `tools/alertmanager-ntfy` |

9. **Restore najtanszaplansza data.** Restore the latest R2 custom-format dump to database and role `najtanszaplansza`, using `pg_restore --no-owner --role=najtanszaplansza --dbname=najtanszaplansza <dump>`. Dumps were produced from source database/user `planszomat`; the destination has the renamed database/user. Supply the destination password through a secure `PGPASSWORD` environment or `.pgpass`, never a command argument or repo file. Do not start scheduled restore-test jobs until the backup Secret and dump are available.
10. **Verify.** Check node readiness, Traefik entrypoints, cert-manager ClusterIssuer readiness, Argo CD app sync, required Secrets and image pulls, each host's DNS/TLS, ZITADEL login and product issuer, database restore/API reads, backups, and monitoring/ntfy delivery.

## Operational notes

- Secrets are out of git; use only the names and key lists above as references. Never paste values into repo files.
- `apps/*` remains Kubernetes manifests plus the existing README files. Keep bootstrap tooling at the repository root.
- `bootstrap/apply.ps1` and `bootstrap/dns-update.ps1` make remote/API changes only when deliberately run by an operator; this repository task does not run them.
