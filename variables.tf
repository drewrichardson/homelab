variable "argocd_chart_version" {
  description = "argo-cd Helm chart version (from https://github.com/argoproj/argo-helm/releases). Check this against the latest release before applying."
  type        = string
  default     = "10.4.0"
}

variable "argocd_namespace" {
  description = "Kubernetes namespace ArgoCD is installed into."
  type        = string
  default     = "argocd"
}

variable "argocd_oidc_client_secret" {
  description = <<-EOT
    Client secret for the "argocd" client in the "homelab" Keycloak realm
    (SSO login). Not committed anywhere -- supply via TF_VAR_argocd_oidc_client_secret
    or a local, gitignored *.tfvars file. Value is stored in 1Password
    ("Homelab - ArgoCD OIDC Client").
  EOT
  type        = string
  sensitive   = true
}
