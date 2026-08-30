# Homelab k3s Cluster - IaC

## Status
- [x] Node 1 (greyskull-1) up, Ubuntu 26.04, k3s control plane, static IP 192.168.1.246
- [x] Node 2 (greyskull-2) up, Ubuntu 26.04, static IP 192.168.1.247, joined k3s as agent
- [x] Node 3 (greyskull-3) up, Ubuntu 26.04, static IP 192.168.1.248, joined k3s as agent
- [x] Full 3-node k3s cluster online (joined via the plain k3s agent install script + token, not
      Terraform). Nodes 2 & 3 are temporarily powered down after this -- wrong physical spot yet --
      k3s-agent is enabled on boot so they'll rejoin automatically once relocated and powered on.
- [x] Terraform bootstrap - installs ArgoCD (this repo)
- [x] ArgoCD app-of-apps repo - [homelab-apps](https://github.com/drewrichardson/homelab-apps),
      takes over everything after this point (Home Assistant, kube-prometheus-stack, MinIO, ...)
- [x] Sealed Secrets - encrypt-in-git secrets (see homelab-apps). Controller's private key backed up
      as a document in 1Password ("Homelab - Sealed Secrets Master Key", Private vault) --
      losing this with no backup makes every SealedSecret in git permanently undecryptable, so if
      the controller is ever reinstalled from scratch, restore this key first via
      `kubectl apply -f <restored-key>.yaml` before anything else touches sealed-secrets.
- [x] Prometheus stack - via Helm, through ArgoCD (see homelab-apps)
- [x] MinIO (self-hosted, via ArgoCD, see homelab-apps) - Terraform state migrated from local file
      to the `s3` backend (`backend.tf`) pointed at MinIO's S3-compatible endpoint at `http://minio`.
      Credentials are a dedicated MinIO user scoped to read/write on just the `terraform-state`
      bucket (not the MinIO root user), passed via `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` env
      vars -- never in `backend.tf` itself. Explicitly wasn't stored in git from the start: state
      contains resource attributes in plaintext (secrets included) and git has no locking, so
      concurrent applies could corrupt it.

## Division of responsibility
- **Terraform**: one-time bootstrap of cluster-critical infra (this repo). Installs ArgoCD and nothing else.
  Not used for ongoing app state -- avoids Terraform and ArgoCD fighting over the same resources.
- **ArgoCD**: everything after bootstrap. Points at a git repo, reconciles continuously.
- **Ansible** (`ansible/`): per-node OS bootstrap for a freshly-installed NUC -- apt update/upgrade
  (with reboot if a new kernel needs it), LVM disk resize, DNS pointed at the UDM, static IP.
  Not used for k3s itself.
- **Node joins**: plain `k3s` agent install script per new node, not Terraform, after Ansible bootstrap.

## Usage

### Terraform (ArgoCD bootstrap)
State lives in MinIO (`backend.tf`), not locally -- export credentials for the scoped
`terraform-state` MinIO user before running any Terraform command:
```
export AWS_ACCESS_KEY_ID="terraform-state"
export AWS_SECRET_ACCESS_KEY="<from your password manager>"
```
1. Check the ArgoCD chart version in `variables.tf` against the latest release before applying:
   https://github.com/argoproj/argo-helm/releases
2. `terraform init`
3. `terraform plan`
4. `terraform apply`
5. Get the initial admin password:
   `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d`

### Ansible (new node bootstrap)
Prereqs before running:
1. Ubuntu installed, your SSH public key added to the node manually
   (`ssh-copy-id -i ~/.ssh/id_ed25519.pub drew@<node's current DHCP IP>`) -- there's no way around
   this one manual step for a brand-new node.
2. **Switch the node off `sudo-rs` before running Ansible.** Ubuntu 26.04 defaults `/usr/bin/sudo`
   to `sudo-rs` (Canonical's Rust reimplementation), whose custom-prompt (`-p`) handling isn't
   compatible with how Ansible detects the sudo password prompt -- every run hangs and times out
   waiting for a prompt it'll never see, no matter the timeout value. Classic GNU sudo ships
   alongside it under `/usr/bin/sudo.ws`; switch to it once per node:
   `sudo update-alternatives --set sudo /usr/bin/sudo.ws` (reversible via
   `sudo update-alternatives --config sudo`).
3. Add a `inventory/host_vars/<hostname>.yml` for the node (static IP/gateway/DNS) if it doesn't
   already exist, and an entry in `inventory/hosts.yml` with its intended final static IP.

Sudo on the nodes is intentionally not passwordless -- `-K` prompts for it once per run:

```
cd ansible
ansible-playbook playbooks/bootstrap_node.yml --limit greyskull-3 \
  -e ansible_host=<node's current DHCP IP> -K
```

Re-running against an already-bootstrapped node is safe (idempotent) -- it should report
`changed=0`. Note the netplan task always intentionally shows the SSH connection dropping as
expected when the IP actually changes -- that run applies directly via `netplan apply`, not
`netplan try`, since there's no one there to press Enter and confirm a `try` in an unattended run
(an unconfirmed `try` silently reverts after its timeout, which is exactly what happened once
during initial development of this playbook).