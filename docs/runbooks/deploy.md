# Deploy (GCP Cloud Run)

```sh
cd infra/terraform
terraform init                 # configure a GCS backend in backend.tf for real environments
terraform apply -var project_id=… -var image=… -var public_url=https://api.example.org \
  -var auth_jwks_url=… -var auth_issuer=…
# add secret values out of band (never in Terraform state):
printf '%s' "$DATABASE_URL" | gcloud secrets versions add database-url --data-file=-
```

Image: `docker build -t $REGION-docker.pkg.dev/$PROJECT/nkwa/api:$SHA apps/api && docker push …`, then
`terraform apply -var image=…` (or `gcloud run deploy nkwa-api --image …`). Migrations run before the new
revision takes traffic: `db/migrate.sh "$DATABASE_LISTEN_URL"` from CI with a migration-only credential.

Rolling deploys are safe for events: outbox delivery is per named consumer, so an old revision never
swallows an event meant for a consumer only the new revision has.
