CILIUM_VERSION := 1.20.5
KUBERNETES_VERSION := 1.36.8
TALOS_VERSION := 1.14.8
TALOS_SCHEMATIC_ID := 806aea9f1e36329539432941306303f3e1ccb881975d1d095797bc082e1051c3
ARGOCD_CHART_VERSION := 10.20.13
ARGOCD_APP_VERSION := 3.6.7

HOMELAB_CTX := admin@k8s-lab

.PHONY: argocd-install
argocd-install:
	kubectl --context $(HOMELAB_CTX) apply -f infra/argocd/00-namespace.yml
	helm --kube-context $(HOMELAB_CTX) upgrade --install argocd argo/argo-cd -n argocd --version $(ARGOCD_CHART_VERSION) -f infra/argocd/values.yaml --wait --timeout 15m

# --- Ephemeral EKS ---
EKS_NAME := k8s-lab-eks
EKS_REGION := us-east-2
EKS_PROFILE := k8s-lab-admin
# Separate kubeconfig, so the default kubectl context stays on the homelab
EKS_KUBECONFIG := $(HOME)/.kube/k8s-lab-eks.yaml
REPO_KEY ?= $(HOME)/.ssh/argocd_k8s_lab
AGE_KEY ?= $(HOME)/.config/sops/age/keys.txt

EKS_AWS := aws --profile $(EKS_PROFILE) --region $(EKS_REGION)
EKS_TF := AWS_PROFILE=$(EKS_PROFILE) terraform -chdir=infra/eks
EKS_KUBECTL := kubectl --kubeconfig $(EKS_KUBECONFIG)
MY_CIDR = $(shell curl -sf https://checkip.amazonaws.com)/32
STATE_BUCKET = k8s-lab-tfstate-$(shell $(EKS_AWS) sts get-caller-identity --query Account --output text)

.PHONY: eks-init eks-up eks-bootstrap eks-down eks-check
eks-init:
	@$(EKS_TF) init -backend-config="bucket=$(STATE_BUCKET)"

eks-up: eks-init
	$(EKS_TF) apply -var admin_cidr=$(MY_CIDR)
	$(EKS_AWS) eks update-kubeconfig --name $(EKS_NAME) --alias $(EKS_NAME) --kubeconfig $(EKS_KUBECONFIG)
	$(MAKE) eks-bootstrap

eks-bootstrap:
	$(EKS_KUBECTL) apply -f infra/argocd/00-namespace.yml -f infra/sops/00-namespace.yml
	$(EKS_KUBECTL) -n sops create secret generic sops-age-key-file --from-file=key=$(AGE_KEY) --dry-run=client -o yaml | $(EKS_KUBECTL) apply --server-side -f -
	$(EKS_KUBECTL) -n argocd create secret generic repo-k8s-lab --from-literal=type=git --from-literal=url=git@github.com:asherb20/k8s_lab.git --from-file=sshPrivateKey=$(REPO_KEY) --dry-run=client -o yaml | $(EKS_KUBECTL) apply --server-side -f -
	$(EKS_KUBECTL) -n argocd label secret repo-k8s-lab argocd.argoproj.io/secret-type=repository --overwrite
	helm --kubeconfig $(EKS_KUBECONFIG) upgrade --install argocd argo/argo-cd -n argocd --version $(ARGOCD_CHART_VERSION) -f infra/argocd/values.yaml --wait --timeout 15m
	$(EKS_KUBECTL) apply -f clusters/eks/root.yaml

eks-down: eks-init
	$(EKS_TF) destroy -var admin_cidr=$(MY_CIDR)
	rm -f $(EKS_KUBECONFIG)
	$(MAKE) eks-check

# Every list should be empty after a teardown
eks-check:
	$(EKS_AWS) eks list-clusters --query clusters
	$(EKS_AWS) ec2 describe-instances --filters Name=tag:eks:cluster-name,Values=$(EKS_NAME) Name=instance-state-name,Values=pending,running,stopping,stopped --query 'Reservations[].Instances[].InstanceId'
	$(EKS_AWS) ec2 describe-vpcs --filters Name=tag:Project,Values=k8s-lab --query 'Vpcs[].VpcId'
	$(EKS_AWS) ec2 describe-volumes --filters Name=status,Values=available --query 'Volumes[].VolumeId'
