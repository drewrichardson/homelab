# Remote state on self-hosted MinIO (S3-compatible), replacing the local
# terraform.tfstate file. See README.md for why: local state can't be seen
# by anything else that needs to plan against this infrastructure (Atlantis,
# a second machine, a teammate), and it can't be safely shared via git
# either -- it contains real secrets in plaintext and git has no locking.
#
# Credentials come from environment variables, never from this file:
#   AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY
# scoped to a dedicated MinIO user with read/write on only this one bucket
# (not the MinIO root credentials).
terraform {
  backend "s3" {
    bucket                      = "terraform-state"
    key                         = "homelab/terraform.tfstate"
    region                      = "us-east-1"
    endpoints                   = { s3 = "http://minio" }
    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    use_path_style              = true
  }
}
