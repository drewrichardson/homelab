# Atlantis lock-conflict test PR -- comment-only change, same project dir as PR #1.
provider "kubernetes" {
  config_path = "~/.kube/config"
}

provider "helm" {
  kubernetes {
    config_path = "~/.kube/config"
  }
}
