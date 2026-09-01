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
        # ArgoCD's RBAC enforcer keys off the OIDC "sub" claim specifically
        # (confirmed via server logs' PermissionDenied lines, which include
        # the exact subject it checked against, for both testuser and
        # drew) -- not email or preferred_username, despite ArgoCD's own
        # docs example (`g, <email>, role:admin`) implying otherwise. The
        # email/username lines below are dead weight kept only because
        # they're already proven harmless; the `sub` line is what actually
        # grants access. New users need their `sub` added here after a
        # first login surfaces it in the server log.
        policy.csv: |
          p, testuser@homelab.local, applications, *, */*, allow
          p, 52d12818-10d2-4962-a9d9-2522ca5e02b0, applications, *, */*, allow
          p, testuser, applications, *, */*, allow
          g, testuser@homelab.local, role:admin
          g, 52d12818-10d2-4962-a9d9-2522ca5e02b0, role:admin
          g, testuser, role:admin
          p, drewrichardson2@gmail.com, applications, *, */*, allow
          p, drew, applications, *, */*, allow
          p, 191af683-ca80-4e80-ac16-db62fa0c8af6, applications, *, */*, allow
          g, drewrichardson2@gmail.com, role:admin
          g, drew, role:admin
          g, 191af683-ca80-4e80-ac16-db62fa0c8af6, role:admin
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
