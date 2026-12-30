# silo

Self-hosted media streaming server

This chart runs the Silo server and, if you turn them on, transcode nodes in pods of their own. It has no subcharts and creates no Secrets and no PersistentVolumeClaims. A chart has the same version as the Silo release it installs. It runs Silo's image without the bundled PostgreSQL, Redis and Meilisearch, as user 1000 and with a read-only root filesystem.

This page covers what is specific to the chart. The [user manual](https://siloserver.org/docs) covers Silo itself.

## Install

The chart needs:

- PostgreSQL 18 with pgvector, and a Secret with its connection URL. The `<cluster>-app` Secret of a CloudNativePG cluster works as it is. Only a superuser can create the `vector` extension, so create it first, for example with a CloudNativePG `Database` resource.
- A Secret with `SECRET_KEY`. Keep a copy apart from your database backups: Silo cannot start on its database without the same key, and nobody can recover it.
- A PersistentVolumeClaim for Silo's own data.

```yaml
database:
  existingSecret: silo-postgres-app
secretKey:
  existingSecret: silo
server:
  persistence:
    data:
      existingClaim: silo-data
media:
  - mountPath: /mnt/media
    volume:
      nfs:
        server: nas.example.com
        path: /media
```

```sh
helm install silo oci://ghcr.io/silo-server/charts/silo --namespace silo --values values.yaml
```

## Optional services

The chart does not run these services. It connects Silo to the ones you run.

### Redis or Valkey

Watch Party rooms and [more than one server](#more-than-one-server) need a Redis-compatible server. If the URL has a password, put it in a Secret and set `redis.existingSecret` instead of `redis.url`. Installs that share a server each need a database number of their own.

```yaml
redis:
  url: redis://valkey:6379/1
```

For automatic failover, run Dragonfly with the [Dragonfly operator](https://github.com/dragonflydb/dragonfly-operator) and set `redis.url` to its Service, here `redis://silo-dragonfly:6379`. Silo needs the flag, because some of its scripts delete keys that they do not declare:

```yaml
apiVersion: dragonflydb.io/v1alpha1
kind: Dragonfly
metadata:
  name: silo-dragonfly
spec:
  replicas: 2
  args:
    - --default_lua_flags=allow-undeclared-keys
```

### Meilisearch

Silo searches the catalog in PostgreSQL unless you choose Meilisearch:

```yaml
server:
  env:
    SILO_SEARCH_PROVIDER: meilisearch
    SILO_MEILISEARCH_URL: http://meilisearch:7700
    SILO_MEILISEARCH_API_KEY:
      valueFrom:
        secretKeyRef:
          name: meilisearch
          key: MEILI_MASTER_KEY
```

- Run the Meilisearch version that [`docker-compose.advanced.yml`](https://github.com/Silo-Server/silo-server/blob/main/docker-compose.advanced.yml) names, and pin it. Meilisearch does not open data that another version wrote.
- Silo builds the index from PostgreSQL and searches PostgreSQL until the index is ready, so the index needs no backup.
- With Redis, someone who scrolls through search results keeps their place when the server restarts.

## Media

Every entry in `media` is mounted read-only, at the same path in the server and in the transcode nodes. Silo stores the paths of your files, so a path must not change after the first scan.

## Transcode nodes

Without `transcode.enabled`, the server transcodes. With it, each transcode node is one pod of a StatefulSet, and the chart declares the nodes to the server, so you add nothing in the web admin.

Every node needs a key of its own, stored under the name of its pod. A release called `silo` uses `silo-transcode-0`, `silo-transcode-1` and so on. Each key carries a node ID. Use IDs that this Silo database never used:

```sh
image=ghcr.io/silo-server/silo-server:latest
kubectl -n silo create secret generic silo-transcode \
  --from-literal=silo-transcode-0="$(docker run --rm --entrypoint silo $image node-key generate --id 1001)" \
  --from-literal=silo-transcode-1="$(docker run --rm --entrypoint silo $image node-key generate --id 1002)"
```

```yaml
transcode:
  enabled: true
  replicas: 2
  existingSecret: silo-transcode
```

- To add a node, add its key to the Secret first, then raise `replicas`. The server does not start while a key is missing.
- A node that you remove stays in Admin > Nodes until you delete it there. To stop using transcode nodes, set `replicas` to 0, delete the nodes in the web admin, then turn `transcode.enabled` off.
- A stopping node finishes its streams for up to `drainTimeoutSeconds`, and an upgrade replaces one node at a time.

Proxy nodes are not part of this chart, because an administrator has to issue each proxy's key in the web admin.

## More than one server

```yaml
server:
  replicas: 2
  strategy:
    type: RollingUpdate
  persistence:
    data:
      existingClaim: silo-data
    downloads:
      existingClaim: silo-downloads
redis:
  url: redis://silo-dragonfly:6379
transcode:
  enabled: true
  replicas: 2
  existingSecret: silo-transcode
```

- Redis is required: set `redis.url` or `redis.existingSecret`.
- Every server mounts the same data and downloads claims, so both must be ReadWriteMany.
- Turn on transcode nodes. A server that transcodes by itself serves that stream only from its own pod, so without nodes your Ingress or Gateway needs session affinity.
- PostgreSQL and Redis need failover of their own, for example a CloudNativePG cluster with `instances: 2` and [Dragonfly](#redis-or-valkey) with `replicas: 2`. A Redis failover can lose the last writes, which can interrupt a stream.
- With `RollingUpdate`, an upgrade replaces one server at a time, and two releases run side by side for a short time. Silo does not support that for every upgrade. See [Upgrades](#upgrades).
- Network access plugins, for example for Tailscale, support only one server.
- On an IPv6 cluster, set `SILO_PEER_URL: "http://[$(POD_IP)]:8080"` in `server.env`.

## Upgrades

The server migrates the database before it answers, which can take many minutes on a large library. Give `helm upgrade --wait`, Flux or Argo CD a long timeout.

Read the release notes before every upgrade. If they ask for a maintenance window, first set `server.replicas` and `transcode.replicas` to 0 and wait until the pods are gone. Then run `helm upgrade` to the new version with your normal values.

## Settings

Set Silo's settings as variables in `server.env`, listed in [`.env.example`](https://github.com/Silo-Server/silo-server/blob/main/.env.example). The chart refuses variables that it sets itself, such as `DATABASE_URL`.

`config` holds the [deployment document](https://siloserver.org/docs/provision-plugins). It goes into a ConfigMap, which is plain text, so reference every secret with `fromEnv` or `fromFile`. Only one server at a time can apply it, so the chart refuses it with more than one replica or with a rolling update.

A change to `config` restarts the server. A change to a Secret does not.

## Values

| Key | Type | Default | Description |
|-----|------|---------|-------------|
| config | object | `{}` | Silo's [deployment document](https://siloserver.org/docs/provision-plugins), which declares plugins and AI providers. Rendered into a ConfigMap as it is, without templating. Reference secrets with `fromEnv` or `fromFile`. Other settings are variables in `server.env`. |
| database.existingSecret | string | `""` | Required. Secret holding the PostgreSQL connection URL. A CloudNativePG cluster's `<cluster>-app` Secret works as it is. |
| database.key | string | `"uri"` | Key of the connection URL in that Secret. |
| fullnameOverride | string | `""` | Replaces the full resource name prefix. |
| httpRoute.annotations | object | `{}` | HTTPRoute annotations. |
| httpRoute.audiobookshelf.hostnames | list | `[]` | Hostnames for Audiobookshelf apps, on a route of their own. |
| httpRoute.enabled | bool | `false` | Expose the server through a Gateway API HTTPRoute. |
| httpRoute.hostnames | list | `[]` | Hostnames of the web app and API. |
| httpRoute.jellyfin.hostnames | list | `[]` | Hostnames for Jellyfin apps, on a route of their own. |
| httpRoute.labels | object | `{}` | HTTPRoute labels. |
| httpRoute.parentRefs | list | `[]` | Gateways and listeners the routes attach to. |
| httpRoute.timeouts | object | `{}` | Timeouts of the route rules. |
| image.digest | string | `""` | Image digest. Used only with the default tag. The release workflow fills it in. |
| image.pullPolicy | string | `"IfNotPresent"` | Image pull policy. |
| image.repository | string | `"ghcr.io/silo-server/silo-server"` | Image repository. The server and the transcode nodes run the same image. |
| image.tag | string | `""` | Image tag. Empty uses the image without bundled services that belongs to the chart's appVersion, `<appVersion>-runtime`. |
| imagePullSecrets | list | `[]` | Secrets for pulling images from a private registry. |
| ingress.annotations | object | `{}` | Ingress annotations. |
| ingress.className | string | `""` | IngressClass name. |
| ingress.enabled | bool | `false` | Expose the server through an Ingress. |
| ingress.hosts | list | `[{"host":"silo.example.com","paths":[{"path":"/","pathType":"Prefix"}]}]` | Ingress hosts and their paths. A path's `port` is `http` (the default), `jellyfin` or `audiobookshelf`. |
| ingress.tls | list | `[]` | Ingress TLS configuration. |
| media | list | `[]` | Media volumes, mounted read-only at the same path in every pod that reads them. `volume` is any Kubernetes volume source. See [Media](#media). |
| metrics.enabled | bool | `false` | Expose the server's Prometheus metrics on port 9090 through a Service of their own. Transcode nodes always serve theirs on port 8080. |
| metrics.serviceMonitor.enabled | bool | `false` | Create Prometheus Operator ServiceMonitors for the server and the transcode nodes. Requires `metrics.enabled`. |
| metrics.serviceMonitor.interval | string | `"30s"` | Scrape interval. |
| metrics.serviceMonitor.labels | object | `{}` | ServiceMonitor labels. |
| metrics.serviceMonitor.scrapeTimeout | string | `"10s"` | Scrape timeout. |
| nameOverride | string | `""` | Replaces the chart name in resource names. |
| redis.existingSecret | string | `""` | Secret holding the connection URL. Use it instead of `url` when the URL has a password. |
| redis.key | string | `"uri"` | Key of the connection URL in that Secret. |
| redis.url | string | `""` | Connection URL of a Redis-compatible server that needs no password, for example `redis://valkey:6379`. |
| secretKey.existingSecret | string | `""` | Required. Secret holding `SECRET_KEY`, which encrypts the credentials that Silo stores. Silo cannot start on its database without the same key, so the chart never generates it. |
| secretKey.key | string | `"SECRET_KEY"` | Key of `SECRET_KEY` in that Secret. |
| server.affinity | object | `{}` | Affinity. |
| server.annotations | object | `{}` | Deployment annotations, for example `reloader.stakater.com/auto: "true"` to restart the pods when a Secret they read changes. |
| server.env | object | `{}` | Environment variables of the server container, keyed by name. A value is a string, or a map with `value` or `valueFrom`. The variables that the chart sets are refused. |
| server.envFrom | list | `[]` | Secrets and ConfigMaps loaded as environment variables. |
| server.initContainers | list | `[]` | Init containers. An init container with `restartPolicy: Always` runs as a sidecar. |
| server.livenessProbe | object | `{"failureThreshold":5,"httpGet":{"path":"/api/v1/health","port":"http"},"periodSeconds":30,"terminationGracePeriodSeconds":30,"timeoutSeconds":5}` | Liveness probe. After it fails, the container has `terminationGracePeriodSeconds` to stop, not the longer time of a normal stop. That can cut off streams that still run. |
| server.nodeSelector | object | `{}` | Node selector. |
| server.persistence.data.existingClaim | string | `""` | Required. Existing PersistentVolumeClaim mounted at `/var/lib/silo`, which holds artwork, plugins, backups and other server state. |
| server.persistence.downloads.existingClaim | string | `""` | Existing PersistentVolumeClaim for downloads that Silo prepared for offline viewing. Required with more than one server. Empty keeps them in the scratch volume, so a restart removes them. |
| server.podAnnotations | object | `{}` | Pod annotations. |
| server.podLabels | object | `{}` | Pod labels. |
| server.podSecurityContext | object | `{"fsGroup":1000,"fsGroupChangePolicy":"OnRootMismatch","runAsGroup":1000,"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. Add the group that owns the media or the GPU device to `supplementalGroups`. |
| server.priorityClassName | string | `""` | PriorityClass of the pod. |
| server.readinessProbe | object | `{"failureThreshold":3,"httpGet":{"path":"/api/v1/ready","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Readiness probe. A stopping server fails it at once and keeps serving for `shutdownDelaySeconds`. |
| server.replicas | int | `1` | Number of server pods. See [More than one server](#more-than-one-server). |
| server.resourceClaims | list | `[]` | Dynamic resource allocation claims of the pod, such as a GPU. Reference them in `resources.claims`. |
| server.resources | object | `{}` | Resource requests and limits. |
| server.runtimeClassName | string | `""` | RuntimeClass of the pod, for example `nvidia` for hardware transcoding. |
| server.scratch | object | `{"emptyDir":{}}` | Volume source of the scratch volume mounted at `/tmp`, which holds transcode segments and live TV buffers. |
| server.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| server.service.annotations | object | `{}` | Service annotations. |
| server.service.port | int | `8080` | Service port of the web app and API. Jellyfin apps use port 8096 and Audiobookshelf apps port 13378 of the same Service. |
| server.service.type | string | `"ClusterIP"` | Service type. |
| server.shutdownDelaySeconds | int | `5` | How long a stopping server keeps serving after it fails readiness. The pod's termination grace period is 125 seconds longer. |
| server.startupProbe | object | `{"failureThreshold":720,"httpGet":{"path":"/api/v1/ready","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Startup probe. Before it listens, a server backs up and migrates the database, or waits up to 60 minutes for another server that does. The default allows two hours. |
| server.strategy | object | `{"type":"Recreate"}` | Deployment update strategy. Keep `Recreate` for one server: the old pod stops before the new one starts, so they never share a volume or a GPU, and two releases never run at once. For more servers, see [More than one server](#more-than-one-server). |
| server.tolerations | list | `[]` | Tolerations. |
| server.topologySpreadConstraints | list | `[]` | Topology spread constraints. Select the pods with the `app.kubernetes.io/instance` and `app.kubernetes.io/component` labels. |
| server.volumeMounts | list | `[]` | Additional volume mounts of the server container. |
| server.volumes | list | `[]` | Additional volumes. |
| transcode.affinity | object | `{}` | Affinity. |
| transcode.annotations | object | `{}` | StatefulSet annotations, for example `reloader.stakater.com/auto: "true"` to restart the pods when a Secret they read changes. |
| transcode.drainTimeoutSeconds | int | `600` | How long a stopping node waits for its streams to finish. The pod's termination grace period is 60 seconds longer. |
| transcode.enabled | bool | `false` | Run transcode nodes in pods of their own. When disabled, the server transcodes. |
| transcode.env | object | `{}` | Environment variables of the transcode container, keyed by name, such as `SILO_NODE_HW_ACCEL`. A value is a string, or a map with `value` or `valueFrom`. The variables that the chart sets are refused. |
| transcode.envFrom | list | `[]` | Secrets and ConfigMaps loaded as environment variables. |
| transcode.existingSecret | string | `""` | Required when enabled. Secret holding one node key per pod, under the pod's name. See [Transcode nodes](#transcode-nodes). |
| transcode.initContainers | list | `[]` | Init containers. An init container with `restartPolicy: Always` runs as a sidecar. |
| transcode.livenessProbe | object | `{"failureThreshold":5,"httpGet":{"path":"/api/v1/health","port":"http"},"periodSeconds":30,"terminationGracePeriodSeconds":30,"timeoutSeconds":5}` | Liveness probe. After it fails, the container has `terminationGracePeriodSeconds` to stop, not the longer time of a normal stop. That can cut off streams that still run. |
| transcode.nodeSelector | object | `{}` | Node selector. |
| transcode.podAnnotations | object | `{}` | Pod annotations. |
| transcode.podLabels | object | `{}` | Pod labels. |
| transcode.podSecurityContext | object | `{"fsGroup":1000,"fsGroupChangePolicy":"OnRootMismatch","runAsGroup":1000,"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}}` | Pod security context. Add the group that owns the media or the GPU device to `supplementalGroups`. |
| transcode.priorityClassName | string | `""` | PriorityClass of the pod. |
| transcode.readinessProbe | object | `{"failureThreshold":3,"httpGet":{"path":"/api/v1/health","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Readiness probe. A draining node still answers it. |
| transcode.replicas | int | `1` | Number of transcode nodes. Each one needs a key in `existingSecret`. |
| transcode.resourceClaims | list | `[]` | Dynamic resource allocation claims of the pod, such as a GPU. Reference them in `resources.claims`. |
| transcode.resources | object | `{}` | Resource requests and limits, for example a GPU. |
| transcode.runtimeClassName | string | `""` | RuntimeClass of the pod, for example `nvidia` for hardware transcoding. |
| transcode.scratch | object | `{"emptyDir":{}}` | Volume source of the scratch volume mounted at `/tmp`, which holds transcode segments and prepared downloads. |
| transcode.securityContext | object | `{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]},"readOnlyRootFilesystem":true}` | Container security context. |
| transcode.sourceAccess | string | `"local"` | Where a node reads media: `local` mounts `media` in the pod, `core` streams it from the server. |
| transcode.startupProbe | object | `{"failureThreshold":720,"httpGet":{"path":"/api/v1/health","port":"http"},"periodSeconds":10,"timeoutSeconds":5}` | Startup probe. A node listens only after it read its configuration from the server, so it allows as long as the server's own. |
| transcode.tolerations | list | `[]` | Tolerations. |
| transcode.topologySpreadConstraints | list | `[]` | Topology spread constraints. Select the pods with the `app.kubernetes.io/instance` and `app.kubernetes.io/component` labels. |
| transcode.volumeMounts | list | `[]` | Additional volume mounts of the transcode container. |
| transcode.volumes | list | `[]` | Additional volumes. |
