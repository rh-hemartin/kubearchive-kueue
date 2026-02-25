# KubeArchive & Kueue

Repository that sets up a simple scenario with KubeArchive and Kueue.

## Installing Kubearchive and Kueue

Run the following:

```bash
kind create cluster
bash setup-kubearchive.sh
```

*Note*: you may need to rerun the script as there is a DB to startup and it may not come up
in time. The sleep time is 15 to avoid waiting too much.

This creates a KinD cluster, installs Cert-Manager, KubeArchive and PostgreSQL
and connects them together.

Then install Kueue using:

```bash
bash setup-kueue.sh
```

## Workloading!

Kueue is configured to cleanup aggresively the workloads, so you should not see
any workload on the default namespace. Run the workload and check for it while it lasts:

```bash
bash run-workload.sh
kubectl get workloads.kueue.x-k8s.io -n default
```

After a while there should be no Workloads, and you should see the log line in the Kueue controller:

```bash
$ kubectl logs -n kueue-system deployments/kueue-controller-manager | grep "Deleted finished workload"
{"level":"debug","ts":"2026-02-25T11:07:58.009442331Z","logger":"events","caller":"recorder/recorder.go:104","msg":"Deleted finished workload due to elapsed retention","type":"Normal","object":{"kind":"Workload","namespace":"default","name":"job-sample-job-lczzd-1f214","uid":"078e3fd
c-b4b8-444b-8199-34dc4beba6aa","apiVersion":"kueue.x-k8s.io/v1beta2","resourceVersion":"1999"},"reason":"Deleted"}
```

## Persisting Workloads with KubeArchive

This leaves us with no traces of the workloads, so we configure KubeArchive to store them
when they are deleted, just to keep track of them after they get deleted by Kueue:

```bash
kubectl apply -f - <<EOF
apiVersion: kubearchive.org/v1
kind: KubeArchiveConfig
metadata:
  name: kubearchive
  namespace: default
spec:
  resources:
  - selector:
      apiVersion: kueue.x-k8s.io/v1beta2
      kind: Workload
    archiveOnDelete: 'true'
EOF
```

Run a new workload, wait for 15 seconds and check the KubeArchive Sink logs. You should
see some lines that talk about the workload successfully wrote to the DB.

```
$ bash run-workload.sh
$ kubectl logs -n kubearchive deployment/kubearchive-sink -f | grep Workload
time=2026-02-25T10:49:00.134Z level=INFO source=github.com/kubearchive/kubearchive/cmd/sink/routers/routers.go:176 msg="Received CloudEvent" event-id=1fedd692-ff7d-49c1-b637-7ffa1845f2ab event-type=org.kubearchive.sinkfilters.resource.archive-on-delete kind=Workload name=job-sample-j
ob-q64fb-59a7c namespace=default trace-id=967a9ee053a78f70cc6d3f066a5bd97f span-id=7f16e337adbb8573
time=2026-02-25T10:49:00.143Z level=INFO source=github.com/kubearchive/kubearchive/cmd/sink/routers/routers.go:106 msg="Successfully wrote object from cloudevent to the database" event-id=1fedd692-ff7d-49c1-b637-7ffa1845f2ab event-type=org.kubearchive.sinkfilters.resource.archive-on-
delete id=5dd99fa4-6f32-4cde-9c12-71871025d0d2 kind=Workload namespace=default name=job-sample-job-q64fb-59a7c trace-id=967a9ee053a78f70cc6d3f066a5bd97f span-id=7f16e337adbb8573
time=2026-02-25T10:49:00.143Z level=INFO source=github.com/kubearchive/kubearchive/cmd/sink/routers/routers.go:239 msg="Resource archived on deletion" event-id=1fedd692-ff7d-49c1-b637-7ffa1845f2ab event-type=org.kubearchive.sinkfilters.resource.archive-on-delete id=5dd99fa4-6f32-4cde
-9c12-71871025d0d2 kind=Workload namespace=default name=job-sample-job-q64fb-59a7c trace-id=967a9ee053a78f70cc6d3f066a5bd97f span-id=7f16e337adbb8573
time=2026-02-25T10:49:00.143Z level=INFO source=github.com/kubearchive/kubearchive/pkg/middleware/logging.go:45 msg="Served request" method=POST status=202 latency=9.421275ms client=10.244.0.32 path=/ errors="" trace-id=967a9ee053a78f70cc6d3f066a5bd97f span-id=7f16e337adbb8573
```

To retrieve it configure the default ServiceAccount to read workloads:

```bash
kubectl port-forward -n kubearchive svc/kubearchive-api-server 8081:8081 &
kubectl create clusterrolebinding default-view-workloads --clusterrole kueue-workload-viewer-role --serviceaccount default:default --dry-run=client -o yaml | kubectl apply -f -
export SA_TOKEN=$(kubectl create token default)
$ curl --silent --insecure -H "Authorization: Bearer ${SA_TOKEN}" https://localhost:8081/apis/kueue.x-k8s.io/v1beta2/workloads | jq -r '.items[] | [.metadata.name, .metadata.namespace] | @tsv'
job-sample-job-4z272-6fc5f      default
```

Jobs and Pods are still floating in the cluster, consuming space, so we configure
KubeArchive to archive Jobs on any change and to delete them when they have completionTime
in their status.

```bash
kubectl apply -f - <<EOF
apiVersion: kubearchive.org/v1
kind: KubeArchiveConfig
metadata:
  name: kubearchive
  namespace: default
spec:
  resources:
  - selector:
      apiVersion: kueue.x-k8s.io/v1beta2
      kind: Workload
    archiveOnDelete: 'true'
  - selector:
      apiVersion: batch/v1
      kind: Job
    archiveWhen: 'true'
    deleteWhen: 'has(status.completionTime)'
EOF
```

We grant permissions to the default account to view jobs and use it to retrieve jobs:

```bash
$ kubectl create clusterrolebinding default-view-jobs --clusterrole kueue-job-viewer-role --serviceaccount default:default --dry-run=client -o yaml | kubectl apply -f -
$ export SA_TOKEN=$(kubectl create token default)
$ curl --silent --insecure -H "Authorization: Bearer ${SA_TOKEN}" https://localhost:8081/apis/batch/v1/jobs | jq -r '.items[] | [.metadata.name, .metadata.namespace] | @tsv'
sample-job-vvq27        default
sample-job-tnrdz        default
sample-job-gx9l5        default
sample-job-k7qnj        default
sample-job-d28fh        default
sample-job-q64fb        default
sample-job-f5lkt        default
sample-job-vlvjp        default
sample-job-c2fjl        default
sample-job-h6cmp        default
```


