# Homelab k3s Cluster

See @README.md for full status and phase plan.

## Working context
- Nodes are physical Intel NUC5i7RYH mini PCs, not cloud VMs -- SSH only, no cloud provider APIs.
- Cluster runtime is k3s (not vanilla kubeadm k8s, not microk8s).
- IaC layering: Terraform bootstraps ArgoCD only. ArgoCD (GitOps) owns everything after that --
  don't have Terraform manage ongoing app/workload state, it'll fight ArgoCD's reconciliation.
- New nodes join via the plain k3s agent install script with the join token, not Terraform.
  Ansible is the fallback if that needs automating later.
- Secrets are handled with Sealed Secrets, not Vault. The controller's private key must be backed
  up outside the cluster (password manager or offline encrypted file) -- losing it makes every
  sealed secret in git permanently unreadable.