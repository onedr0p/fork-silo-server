#!/usr/bin/env bash
# Installs the chart in a throwaway kind cluster with PostgreSQL, Valkey and two
# transcode nodes, and checks that the server accepts the nodes it declares.
#
# SILO_SMOKE_IMAGE  an image on this machine to load and test, such as a local
#                   build of the Dockerfile's runtime target. Unset pulls the
#                   chart's default image.
# SILO_SMOKE_KEEP=1 keeps the cluster.
set -euo pipefail

CNPG_VERSION=1.31.0
POSTGRES_IMAGE=ghcr.io/cloudnative-pg/postgresql:18.7-standard-trixie
VALKEY_IMAGE=docker.io/valkey/valkey:9

chart="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cluster="${SILO_SMOKE_CLUSTER:-silo-smoke}"
ns=silo
work="$(mktemp -d)"
export KUBECONFIG="$work/kubeconfig"
created=0

log() {
  printf '==> %s\n' "$*"
}

finish() {
  local status=$?
  if [[ $status -ne 0 && $created -eq 1 ]]; then
    kubectl get pods --all-namespaces -o wide || true
    kubectl -n "$ns" describe pods || true
    kubectl -n "$ns" logs --all-containers --prefix --tail 200 --selector app.kubernetes.io/instance=silo || true
  fi
  if [[ $created -eq 1 && "${SILO_SMOKE_KEEP:-}" == 1 ]]; then
    log "kept cluster $cluster: KUBECONFIG=$KUBECONFIG"
  else
    if [[ $created -eq 1 ]]; then
      kind delete cluster --name "$cluster" || true
    fi
    rm -rf "$work"
  fi
  exit "$status"
}
trap finish EXIT

log "creating kind cluster $cluster"
kind create cluster --name "$cluster" --wait 2m
created=1

image_args=()
if [[ -n "${SILO_SMOKE_IMAGE:-}" ]]; then
  log "loading $SILO_SMOKE_IMAGE"
  docker tag "$SILO_SMOKE_IMAGE" silo-smoke.invalid/silo:smoke
  docker save silo-smoke.invalid/silo:smoke |
    docker exec -i "$cluster-control-plane" ctr --namespace k8s.io images import --digests -
  image_args=(--set image.repository=silo-smoke.invalid/silo --set image.tag=smoke)
fi

log "installing CloudNativePG $CNPG_VERSION"
kubectl apply --server-side -f "https://raw.githubusercontent.com/cloudnative-pg/cloudnative-pg/release-${CNPG_VERSION%.*}/releases/cnpg-${CNPG_VERSION}.yaml" > /dev/null
kubectl -n cnpg-system rollout status deployment/cnpg-controller-manager --timeout 5m

log "creating PostgreSQL, Valkey, the data claim and the keys"
kubectl create namespace "$ns"
kubectl -n "$ns" apply -f - <<MANIFEST
apiVersion: postgresql.cnpg.io/v1
kind: Cluster
metadata:
  name: silo-postgres
spec:
  instances: 1
  imageName: ${POSTGRES_IMAGE}
  storage:
    size: 1Gi
  bootstrap:
    initdb:
      database: silo
      owner: silo
---
apiVersion: postgresql.cnpg.io/v1
kind: Database
metadata:
  name: silo
spec:
  cluster:
    name: silo-postgres
  name: silo
  owner: silo
  extensions:
    - name: vector
---
apiVersion: v1
kind: Pod
metadata:
  name: valkey
  labels:
    app: valkey
spec:
  containers:
    - name: valkey
      image: ${VALKEY_IMAGE}
      ports:
        - containerPort: 6379
---
apiVersion: v1
kind: Service
metadata:
  name: valkey
spec:
  selector:
    app: valkey
  ports:
    - port: 6379
---
apiVersion: v1
kind: PersistentVolumeClaim
metadata:
  name: silo-data
spec:
  accessModes:
    - ReadWriteOnce
  resources:
    requests:
      storage: 1Gi
MANIFEST

# snk1_<id>_ and 43 base64url characters that decode to 32 bytes.
node_key() {
  printf 'snk1_%s_%s' "$1" "$(openssl rand 32 | base64 | tr '+/' '-_' | tr -d '=\n')"
}
kubectl -n "$ns" create secret generic silo --from-literal=SECRET_KEY="$(openssl rand -base64 48 | tr -d '\n')"
kubectl -n "$ns" create secret generic silo-transcode \
  --from-literal=silo-transcode-0="$(node_key 1001)" \
  --from-literal=silo-transcode-1="$(node_key 1002)"

kubectl -n "$ns" wait cluster/silo-postgres --for=condition=Ready --timeout 10m
kubectl -n "$ns" wait database/silo --for=jsonpath='{.status.applied}'=true --timeout 5m
kubectl -n "$ns" wait pod/valkey --for=condition=Ready --timeout 5m

log "installing the chart"
helm install silo "$chart" \
  --namespace "$ns" \
  --values "$chart/ci/lint-values.yaml" \
  --set redis.url=redis://valkey:6379 \
  --set metrics.enabled=true \
  --set transcode.enabled=true \
  --set transcode.replicas=2 \
  --set transcode.existingSecret=silo-transcode \
  --set-json 'media=[{"mountPath":"/mnt/media","volume":{"emptyDir":{}}}]' \
  "${image_args[@]}" \
  --wait \
  --timeout 15m

log "running helm test"
# helm test succeeds when the chart holds no test.
helm test silo --namespace "$ns" --logs | tee "$work/test.log"
grep -q '^Phase: *Succeeded' "$work/test.log"

log "waiting for the server to reach both nodes"
nodes=""
for _ in {1..30}; do
  nodes="$(kubectl -n "$ns" exec silo-postgres-1 -c postgres -- psql -U postgres -d silo -tAc \
    "select string_agg(name || ' ' || url, E'\n' order by id) from stream_nodes where type = 'transcode' and deployment_managed and healthy")"
  if [[ "$(grep -c . <<< "$nodes")" == 2 ]]; then
    break
  fi
  sleep 3
done
printf '%s\n' "$nodes"
[[ "$(grep -c . <<< "$nodes")" == 2 ]] || { echo "the server does not reach both transcode nodes" >&2; exit 1; }

log "smoke test passed"
