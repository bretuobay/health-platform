# Nkwa Health API on GCP Cloud Run. Region defaults to africa-south1
# (Johannesburg), the nearest GCP region to Ghana. The database is reached by
# URL (Neon for pilot; self-hosted Postgres later), so it lives outside here.
terraform {
  required_version = ">= 1.6"
  required_providers {
    google = { source = "hashicorp/google", version = "~> 6.0" }
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}

locals {
  services = ["run.googleapis.com", "artifactregistry.googleapis.com", "secretmanager.googleapis.com", "monitoring.googleapis.com"]
  # Secrets the API reads; values are added out of band (`gcloud secrets versions add`), never in Terraform state.
  secrets = {
    DATABASE_URL             = "database-url"
    DATABASE_LISTEN_URL      = "database-listen-url"
    PAYSTACK_SECRET_KEY      = "paystack-secret-key"
    HUBTEL_SMS_CLIENT_SECRET = "hubtel-sms-client-secret"
  }
}

resource "google_project_service" "apis" {
  for_each           = toset(local.services)
  service            = each.value
  disable_on_destroy = false
}

resource "google_artifact_registry_repository" "images" {
  repository_id = "nkwa"
  format        = "DOCKER"
  location      = var.region
  depends_on    = [google_project_service.apis]
}

resource "google_service_account" "api" {
  account_id   = "nkwa-api"
  display_name = "Nkwa Health API (runtime)"
}

resource "google_secret_manager_secret" "api" {
  for_each  = local.secrets
  secret_id = each.value
  replication {
    user_managed {
      replicas { location = var.region } # data residency: secrets stay in-region
    }
  }
  depends_on = [google_project_service.apis]
}

# Least privilege: the runtime account can read exactly these secrets, nothing else.
resource "google_secret_manager_secret_iam_member" "api_reads" {
  for_each  = google_secret_manager_secret.api
  secret_id = each.value.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.api.email}"
}

resource "google_cloud_run_v2_service" "api" {
  name                = "nkwa-api"
  location            = var.region
  ingress             = "INGRESS_TRAFFIC_ALL"
  deletion_protection = true

  template {
    service_account = google_service_account.api.email
    scaling {
      # ≥ 1: the outbox relay, LISTEN/NOTIFY fan-out and bed-night accrual run
      # in-process and must not scale to zero.
      min_instance_count = var.min_instances
      max_instance_count = var.max_instances
    }
    containers {
      image = var.image
      ports { container_port = 8080 }
      resources {
        limits   = { cpu = "1", memory = "512Mi" }
        cpu_idle = false # background work (relay, SSE) needs CPU between requests
      }
      startup_probe {
        http_get { path = "/healthz" }
        period_seconds    = 3
        failure_threshold = 20
      }
      liveness_probe {
        http_get { path = "/healthz" }
        period_seconds = 30
      }
      env {
        name  = "AUTH_MODE"
        value = "jwks"
      }
      env {
        name  = "AUTH_REQUIRE_MFA"
        value = "true"
      }
      env {
        name  = "AUTH_JWKS_URL"
        value = var.auth_jwks_url
      }
      env {
        name  = "AUTH_ISSUER"
        value = var.auth_issuer
      }
      env {
        name  = "CORS_ORIGIN"
        value = var.cors_origin
      }
      env {
        name  = "FHIR_BASE_URL"
        value = "${var.public_url}/fhir"
      }
      dynamic "env" {
        for_each = local.secrets
        content {
          name = env.key
          value_source {
            secret_key_ref {
              secret  = google_secret_manager_secret.api[env.key].secret_id
              version = "latest"
            }
          }
        }
      }
    }
    # SSE streams (queue, bed board) are long-lived.
    timeout = "3600s"
  }
  depends_on = [google_secret_manager_secret_iam_member.api_reads]
}

# Public API; authentication is enforced by the app (JWT), not IAM.
resource "google_cloud_run_v2_service_iam_member" "public" {
  name     = google_cloud_run_v2_service.api.name
  location = var.region
  role     = "roles/run.invoker"
  member   = "allUsers"
}

# Availability (PRD 99.9%): uptime check every minute from several regions + alert.
resource "google_monitoring_uptime_check_config" "api" {
  display_name = "nkwa-api /healthz"
  timeout      = "10s"
  period       = "60s"
  http_check {
    path    = "/healthz"
    port    = 443
    use_ssl = true
    accepted_response_status_codes { status_value = 204 }
  }
  monitored_resource {
    type   = "uptime_url"
    labels = { project_id = var.project_id, host = trimprefix(var.public_url, "https://") }
  }
  depends_on = [google_project_service.apis]
}

resource "google_monitoring_alert_policy" "api_down" {
  display_name = "Nkwa API down"
  combiner     = "OR"
  conditions {
    display_name = "Uptime check failing"
    condition_threshold {
      filter          = "metric.type=\"monitoring.googleapis.com/uptime_check/check_passed\" AND resource.type=\"uptime_url\" AND metric.label.check_id=\"${google_monitoring_uptime_check_config.api.uptime_check_id}\""
      comparison      = "COMPARISON_GT"
      threshold_value = 1
      duration        = "120s"
      aggregations {
        alignment_period     = "60s"
        per_series_aligner   = "ALIGN_NEXT_OLDER"
        cross_series_reducer = "REDUCE_COUNT_FALSE"
        group_by_fields      = ["resource.label.host"]
      }
    }
  }
  notification_channels = var.alert_channels
}
