resource "kubernetes_namespace" "argocd" {
  metadata {
    name = var.argocd_namespace
  }
}

resource "helm_release" "argocd" {
  name       = "argocd"
  namespace  = kubernetes_namespace.argocd.metadata[0].name
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  # Namespace is managed by the kubernetes_namespace resource above, not by Helm.
  create_namespace = false

  # SSO login via Keycloak (see homelab-apps' openldap/keycloak Applications) --
  # OIDC configured directly, not via the chart's bundled Dex, since ArgoCD can
  # talk to an OIDC provider natively and Dex would just be a redundant hop.
  # This lives in Terraform rather than homelab-apps because it's config on the
  # Helm release Terraform already owns (argocd-cm/argocd-secret) -- an ArgoCD
  # Application patching those same objects would fight this apply on every
  # sync, the exact Terraform/ArgoCD collision this repo's split is meant to
  # avoid.
  values = [<<-YAML
    dex:
      enabled: false

    configs:
      params:
        server.insecure: true
      cm:
        url: http://argocd
        oidc.config: |
          name: Keycloak
          issuer: http://keycloak/realms/homelab
          clientID: argocd
          clientSecret: $oidc.keycloak.clientSecret
          requestedScopes:
            - openid
            - profile
            - email
      rbac:
        # Granted against every plausible subject identifier (email, the
        # "sub" UUID claim, and preferred_username) -- debugging which
        # claim ArgoCD's RBAC enforcer actually matches against turned out
        # to cost more back-and-forth than just covering all three.
        # drew's own "sub" isn't known yet (assigned by Keycloak on first
        # login/LDAP sync) -- email + username already cover it; add the
        # sub explicitly too if it's ever worth narrowing down for real.
        policy.csv: |
          p, testuser@homelab.local, applications, *, */*, allow
          p, 52d12818-10d2-4962-a9d9-2522ca5e02b0, applications, *, */*, allow
          p, testuser, applications, *, */*, allow
          g, testuser@homelab.local, role:admin
          g, 52d12818-10d2-4962-a9d9-2522ca5e02b0, role:admin
          g, testuser, role:admin
          p, drewrichardson2@gmail.com, applications, *, */*, allow
          p, drew, applications, *, */*, allow
          g, drewrichardson2@gmail.com, role:admin
          g, drew, role:admin
      secret:
        extra:
          oidc.keycloak.clientSecret: ${var.argocd_oidc_client_secret}

    server:
      ingress:
        enabled: true
        ingressClassName: traefik
        hostname: argocd
  YAML
  ]
}
