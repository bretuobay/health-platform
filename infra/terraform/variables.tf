variable "project_id" { type = string }
variable "region" {
  type    = string
  default = "africa-south1" # nearest GCP region to Ghana; see docs/runbooks/data-residency
}
variable "image" {
  type        = string
  description = "e.g. africa-south1-docker.pkg.dev/<project>/nkwa/api:<git-sha>"
}
variable "public_url" {
  type        = string
  description = "https://api.<hospital-domain> (custom domain mapped to the service)"
}
variable "auth_jwks_url" { type = string }
variable "auth_issuer" { type = string }
variable "cors_origin" {
  type    = string
  default = "https://app.nkwa.health"
}
variable "min_instances" {
  type    = number
  default = 1
}
variable "max_instances" {
  type    = number
  default = 10
}
variable "alert_channels" {
  type    = list(string)
  default = []
}
