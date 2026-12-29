# Kubernetes Lab

A single-node Kubernetes cluster on [Talos Linux](https://www.talos.dev/), with [Cilium](https://cilium.io/) for networking and [Argo CD](https://argo-cd.readthedocs.io/) deploying everything else from this repo. The portfolio site is served through a Cloudflare Tunnel, so no ports are open to the internet.

| Path | What it holds |
|---|---|
| `talos/` | Talos schematic and machine config patches (generated configs are gitignored) |
| `infra/` | Cilium, Argo CD, the `sops` namespace, and Terraform for AWS (`bootstrap/`, `eks/`) |
| `platform/` | cloudflared base and overlays |
| `apps/` | Applications |
| `clusters/homelab/` | Argo CD root app and the Applications it manages |
| `clusters/eks/` | Same as above but for temporary EKS cluster |
| `.github/workflows/` | Automatic EKS teardown |
| `Makefile` | Pinned versions, Argo CD install, and `eks-*` targets |

## Rebuild from scratch

Run everything from the repo root.

**You need:**

- `talosctl`, `kubectl` and `helm`
- Kept outside Git:
  - `talos/secrets.yaml`, the Talos cluster secrets
  - `~/.config/sops/age/keys.txt`, the age key that decrypts the secrets in this repo. **It can't be recovered if lost.**
  - `~/.ssh/argocd_k8s_lab`, the read-only GitHub deploy key. If it's lost, create a new one and add it to the repo.

### 1. Cluster

Generate the machine config from the saved `talos/secrets.yaml`, using the versions and schematic ID pinned in the `Makefile`:

```bash
talosctl gen config k8s-lab https://<node-ip>:6443 \
  --with-secrets talos/secrets.yaml \
  --kubernetes-version <KUBERNETES_VERSION> \
  --config-patch @talos/patches/cilium.yaml \
  --config-patch @talos/patches/allow-controlplane-scheduling.yaml \
  --install-image factory.talos.dev/metal-installer/<TALOS_SCHEMATIC_ID>:v<TALOS_VERSION> \
  -t controlplane,worker -o talos/ --force
```

With the node in maintenance mode:

```bash
talosctl apply-config --insecure -n <node-ip> -e <node-ip> --file talos/controlplane.yaml
talosctl bootstrap   # once only
talosctl kubeconfig --force
```

### 2. Cilium

The node stays `NotReady` until this is installed.

```bash
helm repo add cilium https://helm.cilium.io/
helm upgrade --install cilium cilium/cilium --version <CILIUM_VERSION> \
  -n kube-system -f infra/cilium/values.yaml
kubectl get nodes -w
```

### 3. Argo CD

```bash
helm repo add argo https://argoproj.github.io/argo-helm
make argocd-install
```

### 4. Secrets that aren't in Git

The deploy key, so Argo CD can read this repo:

```bash
kubectl -n argocd create secret generic repo-k8s-lab \
  --from-literal=type=git \
  --from-literal=url=git@github.com:asherb20/k8s_lab.git \
  --from-file=sshPrivateKey=$HOME/.ssh/argocd_k8s_lab
kubectl -n argocd label secret repo-k8s-lab argocd.argoproj.io/secret-type=repository
```

The age key, so `sops-secrets-operator` can decrypt everything else:

```bash
kubectl apply -f infra/sops/00-namespace.yml
kubectl -n sops create secret generic sops-age-key-file \
  --from-file=key=$HOME/.config/sops/age/keys.txt
```

### 5. Root app

```bash
kubectl apply -f clusters/homelab/root.yaml
kubectl -n argocd get applications -w
```

Argo CD now installs everything in `clusters/homelab/apps/`. All the apps should end up `Synced` and `Healthy`. If `cloudflared` fails because the `SopsSecret` CRD doesn't exist yet, sync it again once `sops-secrets-operator` is healthy.

### 6. Check and clean up

```bash
curl -sI https://asherinthecloud.com | head -1   # expect 200
```

A rebuild also creates a new Argo CD admin password. Log in, change it, then delete `argocd-initial-admin-secret`.

## Temporary EKS cluster

The same apps also run on Amazon EKS, from the same repo, at `https://eks.asherinthecloud.com`. The cluster only exists while it's in use.

**You need:** `terraform`, the AWS CLI with an admin SSO profile named `k8s-lab-admin`, and the age and deploy keys listed above. `infra/bootstrap` is applied once and stays up. It holds the state bucket, a budget alert and the teardown role.

```bash
aws sso login --profile k8s-lab-admin
make eks-up      # create the cluster, install Argo CD, deploy the apps
kubectl --kubeconfig ~/.kube/k8s-lab-eks.yaml -n argocd get applications
make eks-down    # destroy it and check for leftovers
```

As a safety net, the `eks-teardown` workflow runs hourly and destroys any cluster older than 3 hours. It signs in to AWS through GitHub OIDC, so no AWS keys are stored, and its role can delete the cluster but not create one.