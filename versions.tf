terraform {
  # Atlantis test PR -- comment-only change, no actual diff. Safe to merge/discard.
  required_version = ">= 1.15"

  required_providers {
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.16"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.35"
    }
  }
}
