CILIUM_VERSION := 1.20.5
KUBERNETES_VERSION := 1.36.8
TALOS_VERSION := 1.14.8
TALOS_SCHEMATIC_ID := 806aea9f1e36329539432941306303f3e1ccb881975d1d095797bc082e1051c3
ARGOCD_CHART_VERSION := 10.20.13
ARGOCD_APP_VERSION := 3.6.7

.PHONY: argocd-install
argocd-install:
	kubectl apply -f infra/argocd/00-namespace.yml
	helm upgrade --install argocd argo/argo-cd -n argocd --version $(ARGOCD_CHART_VERSION) -f infra/argocd/values.yaml --wait --timeout 15m