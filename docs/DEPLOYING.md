# Deploying

## Initial deployment

Render and commit the cluster chart under `cluster.infra_repo.path`. That
directory should contain the rendered top-level Applications and the
`appprojects/` subdirectory. Use the same infrastructure URL and path in
the chart values so its child Applications can locate their manifests.

Create the Kubernetes cluster in a separate apply before managing Kubernetes
resources. The Kubernetes and Helm providers use credentials produced by the
cluster module, and the API server may not be accepting connections during the
same apply that creates the cluster. Provision the cluster first:

```bash
tofu apply -var-file ./envs/myenv.tfvars -target=module.platform.module.cluster
```

Wait until the Kubernetes API is reachable, then run a normal plan and apply
the reviewed changes. If Authentik is enabled, exclude its API configuration
during this pass (`-exclude=module.platform.module.authentik`), since the
service will come up through GitOps. OpenTofu creates the seed Secrets before
the Argo CD Helm release. Argo CD then syncs the committed manifests, including
cert-manager and the gateway Certificate.

Once Argo CD creates the Certificate, wait for TLS to be ready:

```bash
kubectl -n berg wait --for=condition=Ready certificate/berg-gateway-tls --timeout=10m
```

After DNS resolves and Authentik is reachable over HTTPS, plan and apply again
with Authentik API configuration included. See the [setup guide](SETUP.md) for
Forgejo, dedicated workers, and seed credential inputs.
