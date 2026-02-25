#!/bin/bash

set -euo pipefail

# kind create cluster

export CERT_MANAGER_VERSION=v1.19.3
kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/${CERT_MANAGER_VERSION}/cert-manager.yaml
kubectl rollout status deployment --namespace=cert-manager --timeout=30s

kubectl apply --server-side -f https://raw.githubusercontent.com/cloudnative-pg/cloudnative-pg/release-1.28/releases/cnpg-1.28.1.yaml
kubectl rollout status deployment -n cnpg-system cnpg-controller-manager
kubectl create ns postgresql --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -f - <<EOF
---
apiVersion: postgresql.cnpg.io/v1
kind: Cluster
metadata:
  name: kubearchive-db
  namespace: postgresql
spec:
  instances: 1
  postgresql:
    pg_hba:
      - hostnossl  all  all  all  reject
  enableSuperuserAccess: true
  imageName: ghcr.io/cloudnative-pg/postgresql:16.6
  storage:
    size: 1Gi
EOF

sleep 15 # We let the DB startup, we could ping the DB but it is more involved

kubectl exec -n postgresql -i pod/kubearchive-db-1 -- psql <<EOF
CREATE DATABASE kubearchive WITH TEMPLATE = template0 ENCODING = 'UTF8' LOCALE_PROVIDER = libc LOCALE = 'en_US.UTF-8';
ALTER DATABASE kubearchive SET "TimeZone" TO 'UTC';

CREATE USER kubearchive WITH ENCRYPTED PASSWORD 'Dat!abas]3Pass*w0rd';
ALTER DATABASE kubearchive OWNER TO kubearchive;
ALTER DATABASE kubearchive SET work_mem TO '64MB';
ALTER DATABASE kubearchive SET enable_bitmapscan = 'on';
EOF

kubectl apply -n kubearchive -f https://github.com/kubearchive/kubearchive/releases/latest/download/kubearchive.yaml
kubectl patch secret -n kubearchive kubearchive-database-credentials \
  --patch='{"stringData": {
"DATABASE_URL": "kubearchive-db-rw.postgresql.svc.cluster.local", 
"DATABASE_PASSWORD": "Dat!abas]3Pass*w0rd" 
}}'

# This makes the re-installation of KubeArchive fails, as spec.suspend is immutable for Jobs.
kubectl patch -n kubearchive jobs.batch kubearchive-schema-migration --patch '{"spec": {"suspend": false}}'
