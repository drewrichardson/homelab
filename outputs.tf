output "argocd_admin_password_command" {
  description = "Run this after apply to retrieve the initial ArgoCD admin password."
  value       = "kubectl -n ${kubernetes_namespace.argocd.metadata[0].name} get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
}
