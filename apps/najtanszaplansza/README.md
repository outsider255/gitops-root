# najtanszaplansza.pl deployment

Argo CD applies the manifests in this directory. Secrets are provisioned out of band and must
exist before an image requiring them is deployed.

Required Secrets in namespace `najtanszaplansza`:

- `ghcr-pull`: registry credentials used by every application workload.
- `najtanszaplansza-db`: `POSTGRES_PASSWORD` and `PLANSZOMAT_DB`.
- `najtanszaplansza-identity`: `ZITADEL_ISSUER`, `OIDC_AUDIENCE`, and `ZITADEL_ROLE_CLAIM`.
- `najtanszaplansza-typesafe`: `TYPESAFE_API_KEY` (catalog-nightly, Jev family judge).
- `najtanszaplansza-anthropic`: `ANTHROPIC_API_KEY` (catalog-nightly reads new offers). Created by
  `najtanszaplansza/scripts/bootstrap-anthropic-secret.ps1`; required once a record version is active.
- `najtanszaplansza-backup`: R2 endpoint and access key (backup and restore-test CronJobs). Created by
  `najtanszaplansza/scripts/bootstrap-backup-secret.ps1`; the token can be re-issued in Cloudflare.


The API accepts only access tokens issued by the configured najtanszaplansza ZITADEL instance for the
configured audience. Administrator routes additionally require the `planszomat.admin` project
role in the configured role claim. The legacy Supabase Secret was deleted 2026-10-31; deleting
the external Supabase project is a separate operational action.
