output "service_url" { value = google_cloud_run_v2_service.api.uri }
output "image_repo" { value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.images.repository_id}" }
output "runtime_service_account" { value = google_service_account.api.email }
