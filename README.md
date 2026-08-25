# Homelab k3s Cluster - IaC

## Status
- [x] Node 1 (greyskull-1) up, Ubuntu 26.04, k3s control plane, static IP 192.168.1.246
- [ ] Nodes 2 & 3 - waiting on power adapters, will join via k3s agent script + token (not Terraform)
- [x] Terraform bootstrap - installs ArgoCD (this repo)
- [ ] ArgoCD app-of-apps repo - takes over everything after this point
- [ ] Sealed Secrets - encrypt-in-git secrets; back up the private key outside the cluster once installed
- [ ] Prometheus stack - via Helm, through ArgoCD, not the OS installer
- [ ] MinIO (self-hosted, via ArgoCD) - once up, migrate Terraform state from local file to
      the `s3` backend pointed at MinIO's S3-compatible endpoint (`terraform init -migrate-state`).
      Not done from the start because MinIO itself will run on this cluster -- chicken-and-egg
      with the bootstrap run. Explicitly not storing state in git: it contains resource attributes
      in plaintext (secrets included) and git has no locking, so concurrent applies could corrupt it.

## Division of responsibility
- **Terraform**: one-time bootstrap of cluster-critical infra (this repo). Installs ArgoCD and nothing else.
  Not used for ongoing app state -- avoids Terraform and ArgoCD fighting over the same resources.
- **ArgoCD**: everything after bootstrap. Points at a git repo, reconciles continuously.
- **Node joins**: plain `k3s` agent install script per new node, not Terraform. Ansible is the right tool
  if this needs automating later.

## Usage
1. Check the ArgoCD chart version in `variables.tf` against the latest release before applying:
   https://github.com/argoproj/argo-helm/releases
2. `terraform init`
3. `terraform plan`
4. `terraform apply`
5. Get the initial admin password:
   `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d`