# Homelab k3s Cluster - IaC

## Status
- [x] Node 1 (greyskull-1) up, Ubuntu 26.04, k3s control plane, static IP 10.20.30.246
- [x] Node 2 (greyskull-2) up, Ubuntu 26.04, static IP 10.20.30.247, joined k3s as agent
- [x] Node 3 (greyskull-3) up, Ubuntu 26.04, static IP 10.20.30.248, joined k3s as agent
- [x] Full 3-node k3s cluster online (joined via the plain k3s agent install script + token, not
      Terraform).
- [x] Home LAN renumbered from `192.168.1.0/24` to `10.20.30.0/24` (all three nodes keep their old
      last-octet, e.g. `.246`). Root cause: `192.168.1.0/24` is one of the two most common default
      subnets on consumer routers, so connecting to the VPN from a network that happened to share it
      made macOS's routing table ambiguous -- it consistently preferred the physical interface over
      the tunnel for that address space (confirmed via `netstat -rn`: a rejected route to the node,
      out `en0` not `utun4`). No client-side fix is reliable while both networks share an address
      space; `10.20.30.0/24` is distinctive enough to avoid that collision going forward.
      Migration notes, since this touches a lot at once on a flat network with no VLANs:
        - Cutover order matters. The UDM's LAN subnet is shared by every device on the network, not
          just the three NUCs -- changing it strands any statically-configured device (the NUCs)
          instantly, even though they're still on the same physical switch. Bridge: add a temporary
          secondary IP in the old subnet on the controlling machine (`sudo ifconfig en0 alias
          192.168.1.50/24`) to keep L2 reachability to the NUCs while migrating them one at a time,
          then remove it once done.
        - `sudo-rs` (Ubuntu 26.04's default sudo) reverted back from the GNU `sudo` pin made during
          original bootstrap -- almost certainly because this same Ansible playbook's first task is a
          full `apt upgrade`, and a `sudo-rs` package update re-registered itself as the higher-priority
          `update-alternatives` choice. Same fix as before (`update-alternatives --set sudo
          /usr/bin/sudo.ws`), just needed again per node.
        - The full playbook's `apt upgrade` step needs real internet access, which a node doesn't have
          the instant its gateway address stops existing. Used `--start-at-task "Check whether an
          existing netplan config is present"` to skip straight to the (internet-independent) netplan
          tasks for the actual cutover; the skipped apt/LVM/lm-sensors tasks are all idempotent and
          get picked up on a normal full run once the node has real internet again.
        - `netplan apply`'s fire-and-forget async task (`poll: 0`, `ignore_errors: true`) can silently
          not take effect with no visible failure in the Ansible output -- confirmed once by checking
          the node directly (`ip addr`, journal) and finding nothing had changed. Running `sudo netplan
          apply` directly over SSH surfaces the real behavior (and can itself hang with no output, since
          it's pulling the address out from under the very SSH session running it -- expected, not a bug).
        - k3s's own server TLS certificate only has the SANs it was generated with baked in --
          `kubectl` connections to the new IP failed x509 verification until `/etc/rancher/k3s/config.yaml`
          got a `tls-san` entry for the new address and `k3s` was restarted to regenerate it.
        - Each node's `k3s-agent` has its own separate config -- `/etc/systemd/system/k3s-agent.service.env`
          (root-only, holds `K3S_URL`) -- pointing at the control plane's *old* IP, unrelated to the
          node's own address changing correctly. Needed a manual edit + `systemctl restart k3s-agent`
          per agent node; even then, `k3s-agent`'s `Type=notify` restart can report `Job ... failed`
          while `Restart=always` quietly retries it to a real success a few seconds later -- checked the
          journal directly rather than trusting that one message.
        - CoreDNS forwards to whatever `/etc/resolv.conf` was inside its own pod at creation time -- a
          snapshot from before the migration, never re-read since (same class of bug as the Prometheus
          Operator's CRD-caching issue below: config read once at startup, never refreshed). Every
          upstream DNS lookup timed out until `kubectl rollout restart deployment coredns -n kube-system`.
        - `argocd-repo-server` crash-looped throughout the DNS outage (it needs to reach `github.com` to
          render manifests) and didn't self-recover once DNS was fixed -- needed its pod deleted to
          break out of `CrashLoopBackOff`'s backoff window.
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
`terraform-state` MinIO user before running any Terraform command. SSO also needs the ArgoCD OIDC
client secret (see below):
```
export AWS_ACCESS_KEY_ID="terraform-state"
export AWS_SECRET_ACCESS_KEY="<from your password manager>"
export TF_VAR_argocd_oidc_client_secret="<from your password manager -- 'Homelab - ArgoCD OIDC Client'>"
```
1. Check the ArgoCD chart version in `variables.tf` against the latest release before applying:
   https://github.com/argoproj/argo-helm/releases
2. `terraform init`
3. `terraform plan`
4. `terraform apply`
5. Get the initial admin password (fallback -- normal login is SSO via Keycloak now):
   `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath="{.data.password}" | base64 -d`

ArgoCD's SSO config (OIDC against Keycloak, ingress, RBAC) lives directly in `main.tf`'s `helm_release`
values rather than in `homelab-apps`, even though everything else app-level lives there -- Terraform
already owns the `argo-cd` Helm release, and `argocd-cm`/`argocd-secret` are objects that release
renders. An ArgoCD Application patching those same objects from `homelab-apps` would fight this Helm
release on every reconciliation, the exact Terraform/ArgoCD collision the repo split is meant to
avoid. See `homelab-apps`' README for the real bugs hit getting SSO working end to end (a wrong
Keycloak component `parentId`, ArgoCD RBAC's actual subject-matching claim not being what the docs'
example implies, Grafana's OAuth redirect URL and role-sync quirks).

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

### Ansible (SSSD/PAM -- LDAP-backed SSH)
The last piece of the "same identity everywhere" goal from the Keycloak/LDAP work (see
`homelab-apps`' README): SSH now authenticates against the same LDAP directory as ArgoCD/Grafana
SSO, on top of (not instead of) the existing key-based access for `drew`.

```
cd ansible
ansible-playbook playbooks/setup_sssd.yml --limit greyskull-1 -K
```

LDAP is reached via its Kubernetes ClusterIP directly (`10.43.143.76`, hardcoded in the playbook) --
confirmed reachable from every node's own network stack, not just from pods, since kube-proxy's
iptables rules apply to node-originated traffic too. No NodePort/LoadBalancer needed. The bind
password for directory searches is pulled live from the cluster via a `lookup('pipe', 'kubectl ...
')` at playbook-run time -- never written to git, never typed by hand.

**Two real bugs hit verifying this end to end** (verification meant an actual `ssh testuser@<node>`
login with the real LDAP password via `sshpass`, not just checking that `sssd` was `active`):

1. **NSS lookups (`getent passwd testuser`) came back completely empty**, despite `sssd` running
   with no errors. Cause: OpenLDAP doesn't permit anonymous binds (confirmed: an unauthenticated
   `ldapsearch` for the same base DN returns `32 No such object`, not an empty result -- the
   directory won't even reveal the entry exists). SSSD needs its own authenticated bind for
   directory *searches*, separate from the actual user's own login bind -- added via
   `ldap_default_bind_dn`/`ldap_default_authtok` in `templates/sssd.conf.j2`.
2. **SSH login failed with `pam_sss: ... 6 (Permission denied)`** even after fixing #1 and
   confirming the exact same password worked via a direct `ldapwhoami` bind from the same node.
   `/var/log/sssd/sssd_homelab.local.log` showed the real cause: `START TLS result: Protocol
   error(2), unsupported extended operation`, then the whole LDAP domain marked offline.
   `ldap_id_use_start_tls = false` (already set) only covers the search/ID connection --
   *authentication* attempts STARTTLS regardless and fails outright, since `openldap` has TLS off
   entirely (a Phase 1 decision, traffic never leaves the cluster network). Needs its own explicit,
   deliberately scary-named opt-out: `ldap_auth_disable_tls_never_use_in_production = true`.

**Full migration -- SSH now goes through LDAP too, key-based, not just password.** Original plan was
password-only for LDAP users (real accounts kept using local key-based SSH). Went back and did the
full migration: LDAP-stored SSH keys (`sshPublicKey` attribute, `openssh-lpk` schema -- already loaded
on the openldap chart's image, no schema changes needed) plus `sss_ssh_authorizedkeys` wired into
`sshd` via `AuthorizedKeysCommand`, so key auth works identically to before, just resolved through
SSSD instead of a local `authorized_keys` file.

*Config needed for key lookup specifically* (on top of everything above):
- `ldap_user_ssh_public_key = sshPublicKey` -- tells SSSD which attribute holds the key
- `ldap_user_extra_attrs = sshPublicKey` -- actually requests that attribute in the LDAP search;
  the option above alone only tells SSSD what to *treat* as the key *if* already cached, doesn't
  request it
- `services = nss, pam, ssh, ifp` -- `ssh` and `ifp` (InfoPipe, the D-Bus responder) are separate
  SSSD responders from `nss`/`pam`; without both, `sss_ssh_authorizedkeys` returns nothing (exit 0,
  no output -- not an error) even though the key is right there in LDAP
- `[ifp]` section, `user_attributes = +sshPublicKey` -- `ifp` restricts which attributes it exposes
  over D-Bus by default; needs its own explicit allowlist on top of the LDAP-search-side config
- `sssd-tools` package -- provides the `sss_ssh_authorizedkeys` binary itself, easy to miss since
  `sssd`/`sssd-ldap`/`libnss-sss`/`libpam-sss` don't pull it in

**Real collision found for `drew` specifically, not present for `testuser`**: a Grafana account
already existed with login `drew` (created manually, unrelated to any of this SSO work) -- Grafana's
`login` field is unique, so OAuth account creation for the LDAP identity failed outright until the
old local account was deleted (see `homelab-apps` README for the Grafana side of this).

**Migrating each NUC's actual SSH identity was the trickiest part**, since `nsswitch`'s `files sss`
order means a local account always shadows an LDAP one of the same name -- `drew` the LDAP user was
invisible for SSH specifically as long as local `drew` still existed. The safe sequence used on all
three nodes, one at a time:
1. Add an explicit `sudoers.d` rule for `drew` (`drew ALL=(ALL:ALL) ALL`) *before* touching the
   account at all -- sudo access shouldn't depend on group membership carrying over correctly
   through a rename, so it doesn't need to.
2. **Rename, don't delete**, the local account: `usermod -l drew-local drew`. Instant, safe
   rollback (`usermod -l drew drew-local`) if anything goes wrong -- the alternative, deleting it,
   isn't reversible.
3. `usermod -l` refuses to rename a user with any active process running under that UID --
   including the very SSH session running the rename command itself, a chicken-and-egg problem for
   renaming the account you're currently logged in as. Fixed by scheduling the rename (and the
   home-directory chown, and an SSSD cache clear) via `systemd-run --on-active=30 ...` as a detached
   transient unit, then disconnecting -- it fires after the session that scheduled it is already gone.
4. `chown -R` the existing `/home/drew` to the LDAP uid, rather than starting fresh at a new path --
   preserves everything already there (confirmed: `.bash_history`, `.ansible`, etc. all intact after
   cutover).
5. Verify with a real SSH login (not just `getent`) before moving to the next node.

**The other real gotcha, only on greyskull-3**: `sss_ssh_authorizedkeys` silently returned nothing
(exit 0, no output, no error anywhere) for a long stretch despite byte-identical config, package
versions, and AppArmor/D-Bus state to the other two nodes -- confirmed via direct side-by-side
comparison, all identical. AppArmor denials, D-Bus policy, and package versions were all
conclusively ruled out. Eventually resolved after enough `systemctl stop sssd; rm -f
/var/lib/sss/db/* /var/lib/sss/mc/*; systemctl start sssd` cycles (more than the other two nodes
needed) plus a full reboot -- SSSD's cache on that node needed unusually persistent flushing to
actually take the new config. Root cause not fully isolated; noted here honestly rather than
claimed with false precision.