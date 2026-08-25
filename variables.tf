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
