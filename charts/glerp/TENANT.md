# Provisioning a GLerp tenant with the chart

Set `tenant.enabled=true` to make the chart manage the full per-tenant footprint that used to
be applied by hand (see the historical `helm-charts/docs/glerpSiteInstallTemplate`). One
tenant per namespace; the **release namespace is the tenant name**.

## What the chart creates (when `tenant.enabled=true`)

Gated by `tenant.enabled` and per-object sub-toggles (all default ON except the ZAP label):

| Object | Template | Toggle |
|---|---|---|
| ServiceAccount `<ns>-sa` + `secret-reader` Role/RoleBinding | `serviceaccount.yaml`, `rbac-secret-reader.yaml` | `serviceAccount.create`, `rbac.secretReader.enabled` |
| Traefik IngressRoute → glerp (`<ns>.<domain>`, in `traefik-system`) | `tenant/ingressroute-app.yaml` | `tenant.ingressRoute.enabled` |
| Traefik IngressRoute `minio-<ns>.<domain>` → MinIO S3 API (Service `minio:80`, not the web console) | `tenant/ingressroute-minio.yaml` | `tenant.minio.enabled` |
| cert-manager Certificate (leaf) | `tenant/certificate.yaml` | `tenant.certificate.enabled` |
| ESO ExternalSecrets: ca-trust, mariadb-root, minio-creds, ghcr-cred | `tenant/externalsecrets.yaml` | `tenant.externalSecrets.enabled` |
| ESO Password Generators + PushSecrets (seed Vault) | `tenant/vault-seed.yaml` | `tenant.vault.pushSecrets.enabled` |
| MinIO Tenant (Vault KMS, DirectPV) | `tenant/minio-tenant.yaml` | `tenant.minio.enabled` |
| Velero daily backup Schedule | `tenant/velero-schedule.yaml` | `tenant.velero.enabled` |
| Uptime-probe Service (labeled for glerp-monitoring) | `tenant/monitoring-probe-service.yaml` | `tenant.monitoringProbe.enabled` |
| NetworkPolicies: tenant ingress isolation (SOC 2 G-2) | `tenant/networkpolicy.yaml` | `tenant.networkPolicy.enabled` |
| NetworkPolicy: no connections to the management network (SOC 2 G-28) | `tenant/networkpolicy.yaml` + `tenant/_management-network.tpl` | `tenant.networkPolicy.managementEgressBlock.enabled` |

**Secret seeding is automated.** The ESO `Password` generators create the mariadb-root and
minio access/secret keys in-cluster and `PushSecret` writes them INTO Vault
(`updatePolicy: IfNotExist` — generated once, never overwritten on re-install/upgrade). The
ExternalSecrets then sync them back. **No more manual `openssl rand` in the vault pod.**

## Tenant isolation (NetworkPolicies)

`tenant.networkPolicy.enabled` (default on) adds ingress-only NetworkPolicies, labelled
`glerp.io/policy=tenant-isolation`. A tenant's pods accept connections only from:

- their own namespace (app ↔ MariaDB, Valkey, MinIO, KES);
- Traefik (`tenant.ingressRoute.traefikNamespace`) → nginx on `nginx.service.port`, and → MinIO :9000
  for the `minio-<ns>` route;
- the MinIO Operator → MinIO :9000 and KES :7373;
- the monitoring namespaces → MinIO :9000 (metrics).

Outgoing traffic is open except to the management network (next section). Another namespace calling a site by its in-cluster address is
refused; integrations (GLerp AI engine, intake, other sites) use the site's public URL through
Traefik. Add a site-specific exception with `tenant.networkPolicy.extraIngress`. Needs a
NetworkPolicy-enforcing CNI (Calico on every Green Llama cluster). Kubelet health checks are not
affected. Turning it off removes the policies on the next upgrade.

**First upgrade of an existing tenant:** sites that carried the hand-applied SOC 2 pilot set
(`g2-*`, label `soc2/g2=pilot`: backuptest, glfam, greenllama) get the chart's `glerp-tenant-*`
policies alongside it; then remove the old set with
`kubectl -n <ns> delete networkpolicy -l soc2/g2=pilot`.

### Management network block (SOC 2 G-28)

`glerp-tenant-deny-management-egress` (label `glerp.io/policy=management-block`) lets a site's pods
connect anywhere **except** the management network: the Harvester servers' management subnet, the
iDRACs, the Rancher management cluster and its VIPs, and the jumpbox. A compromised site therefore
cannot reach the servers' consoles or the management cluster's sign-in pages. The internet, the
site's own pods and services, other in-cluster services and the nodes stay reachable.

**The address list lives in one file: [`templates/tenant/_management-network.tpl`](templates/tenant/_management-network.tpl).**
Each entry is commented with what it is. When the management layer changes (a server, iDRAC,
Rancher node, VIP or jumpbox added, removed or re-addressed), edit that file, following its rules:

1. Write each range on its own boundary (a /31 starts on an even address, a /28 on a multiple of
   16); the file has a one-line Python check.
2. Never list a cluster node, the pod range `10.42.0.0/16`, the service range `10.43.0.0/16` or a
   Traefik/MetalLB address: sites would lose their database, DNS or routing.
3. Release the chart; every site picks up the new list on its next upgrade.
4. Re-run the SOC 2 checks (`soc2-readiness` `network-policy-draft/run-g28-checks.sh`) and keep the
   output as evidence.

A cluster on a different network can replace the list with
`tenant.networkPolicy.managementEgressBlock.blockedCIDRs`. An empty resulting list fails the
install rather than rendering an empty block. Like the G-2 policies it is on by default, survives
`--reuse-values` upgrades, and is removed only by setting `managementEgressBlock.enabled=false` or
`tenant.networkPolicy.enabled=false`.

Check a site: `kubectl -n <ns> get networkpolicy -l glerp.io/policy=management-block`.

## Routing & TLS (IngressRoute)

The app IngressRoute is created in **`traefik-system`** (matching the established pattern) and
serves `https://<ns>.<domain>` using the cluster-wide wildcard TLS secret. Because it lives in
`traefik-system`, **install/upgrade must be run by an admin** (Rancher, or a cluster-admin
kubeconfig) — a namespace-scoped account cannot create it there.

Configurable under `tenant.ingressRoute`:

| Value | Default | Purpose |
|---|---|---|
| `enabled` | `true` | create the app IngressRoute |
| `traefikNamespace` | `traefik-system` | namespace the IngressRoute is created in |
| `entryPoints` | `[websecure]` | Traefik entrypoints |
| `tls.enabled` | `true` | serve TLS |
| `tls.secretName` | `""` → `tenant.tlsSecretName` (`letsencrypt-greenllama-tech-tls`) | per-route TLS secret override |
| `tls.options` | `{}` | merged verbatim into `spec.tls` (e.g. `certResolver`, `domains`) |
| `middlewares` | `[]` | Traefik middlewares (`[{name, namespace}]`) |
| `pathPrefix` | `/` | route `PathPrefix` |
| `matchExtra` | `""` | extra match appended with `&&` (e.g. `Headers(...)`) |
| `annotations` | `{}` | extra annotations on the IngressRoute |

### Uptime monitoring URL

The `glerp-monitoring-probe` Service is annotated with the public URL the uptime probe hits.
Precedence: `tenant.monitoringProbe.publicUrl` (full override) → `https://<ns>.<domain>[:port]`
where the port comes from `tenant.externalPort`.

- **Production** (standard :443): leave both empty → `https://<ns>.<domain>`.
- **Dev cluster** (reached on **:10443**, NATed to :443): set `tenant.externalPort: 10443`
  → `https://<ns>.<domain>:10443`.

### Vault KV mount

Per-tenant secrets live under the `tenant.vault.mountPath` KV v2 mount (default `secret`).
ExternalSecrets read `<mount>/data/<ns>/...` (raw KV v2 API path) and PushSecrets write
`<mount>/<ns>/...` (ESO adds `data/`); both resolve to the same secret. Keys/passwords are
generated by ESO and pushed to Vault — they are **never** in the chart (except the plain
test creds in `values.glerp-ci-test.yaml`, which exists only because glerp-ci has no Vault).

The TLS secret is referenced by name only, so the wildcard `letsencrypt-greenllama-tech-tls`
must be present in `traefik-system` (it is cluster-wide/replicated in prod).

## MinIO capacity & topology (default)

The per-tenant MinIO store defaults to **1 pool × 4 servers × 1 volume × 6Gi** →
**24Gi raw ≈ 12Gi usable** (erasure coding EC:2+2). One erasure set of four DirectPV drives,
one drive per node on a 4-node cluster, so losing any single node keeps read **and** write
quorum. Encryption-at-rest (SSE-KMS) is independent of this shape.

- **Match `tenant.minio.servers` to the storage-node count.** The default `4` assumes four
  storage nodes each with one DirectPV drive; on a differently-sized cluster set `servers`
  to the node count so the erasure set spreads one-drive-per-node.
- **Pools are immutable.** `servers` / `volumesPerServer` cannot be changed on an existing
  Tenant — the shape applies only to **new** installs. Grow capacity by appending to
  `tenant.minio.extraPools` (a new additive pool), never by editing the defaults on a live
  tenant. Reshaping an existing tenant requires delete + recreate (back up the bucket first).
- Prior installs may be on the older **2 pools × 2 servers × 2 volumes × 3Gi** shape (same
  12Gi usable); that is fine and should be left as-is — do not attempt to reshape it.

## File attachments → MinIO (DFP External Storage, automated)

`dfp_external_storage` is bundled in the image, and the create-site job (after migrate)
**auto-configures a `DFP External Storage` doc** so file attachments are stored in the
per-tenant MinIO bucket instead of the local volume. It is **idempotent** (upsert keyed by
title `minio-<ns>-attachments`) and runs on every install/upgrade.

Toggle: `tenant.dfp.enabled` (default **true**). It is skipped automatically if the
`dfp_external_storage` app or the `<ns>-minio-creds` secret is absent.

The generated doc uses (`<ns>` = release namespace):

| Field | Value |
|---|---|
| Title | `minio-<ns>-attachments` |
| Write enabled | ✓ |
| Type | S3 Compatible |
| host:port (endpoint) | `minio.<ns>.svc.cluster.local:80` |
| Secure | ✗ |
| Bucket name | `<ns>` |
| Region | `auto` |
| Access / Secret Key | from the `<ns>-minio-creds` secret (Vault-synced in prod) |
| Folder(s) | `Home/Attachments`, `Home` |
| Use presigned urls | ✗ |
| Doctypes ignored | `Data Import`, `Prepared Report` |

Because it's idempotent, editing the doc in the UI is safe until the next upgrade, which
re-asserts these values. To customise per-tenant, either disable `tenant.dfp.enabled` and
configure DFP by hand, or adjust the values in `templates/job-create-site.yaml`.

## External prerequisites (NOT done by the chart)

These require Vault-admin or cluster-admin and stay outside the chart:

### 1. Namespace (create first)
```bash
kubectl create namespace <tenant>
```
Deploy the release into it (`helm install <tenant> green-llama/glerp -n <tenant> ...`).

### 2. Per-tenant Vault policy + k8s-auth role (`<tenant>-app-role`)
This governs what the tenant's **app pods** (`<tenant>-sa`) may read from Vault. It does NOT
govern the ESO PushSecrets — those write via the shared ESO identity (see step 3). Run once
per tenant (CI `deploy_image.yml` does this via AppRole). In the Vault pod / with a token:

```bash
TENANT=<tenant>
cat > /tmp/${TENANT}-policy.hcl <<EOF
path "secret/data/${TENANT}/*"                  { capabilities = ["read"] }
path "secret/metadata/${TENANT}/*"              { capabilities = ["read","list"] }
path "auth/kubernetes/role/${TENANT}-app-role"  { capabilities = ["read"] }
path "secret/data/github/ghcr-cred"             { capabilities = ["read"] }
EOF
vault policy write ${TENANT}-policy /tmp/${TENANT}-policy.hcl

vault write auth/kubernetes/role/${TENANT}-app-role \
  bound_service_account_names=${TENANT}-sa \
  bound_service_account_namespaces=${TENANT} \
  policies=${TENANT}-policy \
  audience="https://kubernetes.default.svc.cluster.local" \
  ttl=24h
```

### 3. Write-capable ESO store for PushSecrets (ONE-TIME per cluster) — REQUIRED

ESO's default `vault-backend` store authenticates as `eso-universal-reader`, which is
**read-only** — so the chart's PushSecrets (which seed the mariadb/minio creds into Vault)
**cannot write through it**. Create a dedicated write store once per cluster; the chart's
PushSecrets target it by default (`tenant.vault.pushSecrets.store: vault-pushwriter`).

```bash
# Vault policy: create/read/update on tenant KV paths (the `+` glob = the namespace segment).
vault policy write eso-pushwriter - <<'HCL'
path "secret/data/+/*"     { capabilities = ["create","read","update"] }
path "secret/metadata/+/*" { capabilities = ["create","read","update","list"] }
HCL

# Vault k8s-auth role bound to the SAME ESO ServiceAccount as the reader, but write policy:
vault write auth/kubernetes/role/eso-pushwriter \
  bound_service_account_names=external-secrets \
  bound_service_account_namespaces=external-secrets \
  audience="https://kubernetes.default.svc.cluster.local" \
  policies=eso-pushwriter ttl=24h
```
```yaml
# ClusterSecretStore that auths as eso-pushwriter (kubectl apply as admin):
apiVersion: external-secrets.io/v1
kind: ClusterSecretStore
metadata: { name: vault-pushwriter }
spec:
  provider:
    vault:
      server: http://vault-active.vault-system.svc.cluster.local:8200
      path: secret
      version: v2
      auth:
        kubernetes:
          mountPath: kubernetes
          role: eso-pushwriter
          serviceAccountRef:
            name: external-secrets
            namespace: external-secrets
            audiences: ["https://kubernetes.default.svc.cluster.local"]
```
> Verify: `kubectl get clustersecretstore vault-pushwriter` → Ready. After a tenant install,
> `kubectl get pushsecret,externalsecret -n <tenant>` should all be Synced, and
> `vault kv get secret/<tenant>/minio-creds` should show the pushed keys.

### 3b. KES Vault policy + k8s-auth role for MinIO encryption (ONE-TIME per cluster) — REQUIRED

MinIO encryption-at-rest (SSE-KMS) is provided by **KES**, which talks to Vault as a **KV v2
client** over its own k8s-auth JWT — the KMS root key never lands in a K8s Secret. Like the
`eso-pushwriter` store above, this is a **single cluster-wide** policy + role that **every tenant
shares** — run it ONCE per cluster, NOT per install. The policy wildcards the namespace path
segment (`+`), and the role binds to the `*-minio-tenant-kes` ServiceAccount across all
namespaces. Adding a new GLerp site then needs **no Vault commands** — the chart templates the
per-tenant K8s side (the `<ns>-minio-tenant-kes` SA, `kes-config-secret`, the KES sidecar) and KES
authenticates against this shared role. (Separate from `<tenant>-app-role` — leave that alone.)

```bash
# KES creates+manages each tenant's root key at secret/<ns>/minio-kes/root-key/<ns>-minio-key.
# The `+` matches the namespace segment; the /* child paths are REQUIRED (KES appends the logical
# key name as a further path segment).
vault policy write glerp-minio-kes - <<'HCL'
path "secret/data/+/minio-kes/root-key"       { capabilities = ["create","read","update"] }
path "secret/data/+/minio-kes/root-key/*"     { capabilities = ["create","read","update"] }
path "secret/metadata/+/minio-kes/root-key"   { capabilities = ["read","list"] }
path "secret/metadata/+/minio-kes/root-key/*" { capabilities = ["read","list"] }
HCL

vault write auth/kubernetes/role/glerp-minio-kes \
  bound_service_account_names="*-minio-tenant-kes" \
  bound_service_account_namespaces="*" \
  policies=glerp-minio-kes \
  audience="https://kubernetes.default.svc.cluster.local" \
  ttl=24h
```

> Verify: `vault policy read glerp-minio-kes` and `vault read auth/kubernetes/role/glerp-minio-kes`.
> (Role name = chart value `tenant.minio.kes.vaultRole`, default `glerp-minio-kes` — keep in sync
> if you rename.) Nothing pre-populates the root-key secret — KES writes it on first key create.
> After each install the chart's post-install hook pins the KES↔MinIO cert identity and enables
> SSE-KMS on the `<ns>` bucket automatically; verify with
> `mc stat <alias>/<ns>/<a-newly-uploaded-object>` →
> `Encryption: SSE-KMS (arn:aws:kms:<ns>-minio-key)`.

#### Key scoping across namespaces (current model + isolation note)

**Each tenant has its own encryption key and its own key storage path** — keys are NOT shared:
- Key name: `<namespace>-minio-key` (unique per tenant).
- Vault storage path: `secret/<namespace>/minio-kes/root-key/…` (per-namespace path).

**What is shared is the Vault k8s-auth *role* (`glerp-minio-kes`), not the key.** The role is
just the authentication mechanism; its policy scopes each request to
`secret/data/+/minio-kes/root-key` where `+` matches the caller's own namespace segment, so a
given request only ever reads one namespace's path.

**Known residual isolation gap (accepted, documented):** because the role binds
`bound_service_account_names="*-minio-tenant-kes"` across `bound_service_account_namespaces="*"`,
Vault has no way to bind a caller's *own* namespace to which `+` segment it may touch. So a KES
pod in namespace A, using its legitimate SA, could in principle authenticate and read namespace
B's `secret/data/B/minio-kes/root-key`. The **keys themselves remain separate** (per-tenant), and
all KES pods are operator-managed with the same trust level — but this cross-namespace *reach* is
a real (if narrow) finding for a strict multi-tenant isolation control.

**Why not tighter today:** the clean fix is Vault **templated ACL policies** (one policy that
self-scopes to `{{identity…service_account_namespace}}`), which is a **Vault Enterprise-only**
feature — this cluster runs **Vault Community Edition**, so it is not available. The CE-compatible
alternative is a genuine **per-tenant** `<ns>-minio-kes` policy+role, auto-created by a Helm hook
at install (a per-tenant Vault provisioner). That tightening is **deferred**: the current
shared-role model is in production and working; per-tenant roles are a future hardening step, not a
blocker. Get encryption working first, tighten isolation second. See
`docs/ENCRYPTION-ARCHITECTURE.md` for the current architecture.

**Backfilling existing (pre-encryption) data** — per-site, NOT a cluster prereq: SSE-KMS is not
retroactive; it only encrypts objects written *after* it is enabled. Existing objects stay
plaintext until rewritten (path is unchanged). Re-encrypt in place, scheduled per site by data
volume (maintenance window recommended for large live buckets — full read+write of every byte):

```bash
mc cp --recursive <alias>/<ns>/ <alias>/<ns>/
```

Do not block new-write protection on this: the hook protects all new writes immediately; run the
backfill on its own timeline.

### 3c. Troubleshooting KES encryption (if a site's KES isn't working)

The chart config is correct; encryption failures are almost always ONE of these operational
issues (each masks the next — work down the list). Verify success at any point with, from a MinIO
pod (container name `minio`): `mc alias set l http://localhost:9000 <ak> <sk>` (creds in
`<ns>-minio-creds`) then `mc admin kms key status l` → expect `Encryption ✔ / Decryption ✔`.

1. **No KES pods / no `<ns>-minio-tenant-client-tls` secret; Tenant stuck at `Initialized`.**
   The MinIO Operator isn't reconciling the tenant's `spec.kes` (common on a long-running operator
   pod with a stale cache). **Fix (once per cluster):**
   `kubectl -n minio-operator rollout restart deploy/minio-operator`. Within ~2min the operator
   generates the KES certs and starts KES pods for every tenant. (A `force-sync` annotation does
   NOT fix this; the restart does.)
2. **KES pods up but `mc` shows `_pending_` identity / KES rejects MinIO.** Re-run the chart
   upgrade so the activate hook patches the real cert identity, or patch `kes-config-secret`
   `policy.minio.identities` with `sha256(DER pubkey)` of `<ns>-minio-tenant-client-tls`/`public.crt`.
3. **`insufficient permissions to perform KMS operation` OR `SetEncryption is not supported for
   filesystem` on a FRESH install.** This is the KMS cold-start race: MinIO initializes its IAM
   subsystem (which needs KMS) before KES's Vault session is usable, so IAM ends up partially
   initialized and MinIO then rejects the KMS op — the `filesystem` wording is misleading (the
   backend is Erasure). The `job-minio-kes-activate` hook handles this automatically (it bounces
   **KES then MinIO** once the cluster is settled, then activates). **Manual fix if needed:** once
   the cluster is quiet, bounce the KES pods, then the MinIO pool pods, then re-run activation:
   ```
   kubectl -n <ns> delete pod -l v1.min.io/kes=<ns>-minio-tenant-kes      # KES first, wait Ready
   kubectl -n <ns> delete pod -l v1.min.io/tenant=<ns>-minio-tenant       # then MinIO, wait Ready
   # then, from a MinIO pod:
   mc admin kms key create l <ns>-minio-key ; mc encrypt set sse-kms <ns>-minio-key l/<ns>
   ```
   Expect `Encryption ✔ / Decryption ✔`. (Bouncing KES alone is NOT enough — MinIO must re-init IAM
   against the healthy KMS, which needs the MinIO bounce.) Full detail:
   `docs/ENCRYPTION-ARCHITECTURE.md` §1.4.
   - The Vault policy/role are correct if `vault read auth/kubernetes/role/glerp-minio-kes` shows
     the `glerp-minio-kes` policy; prove the write path with `vault write
     auth/kubernetes/login role=glerp-minio-kes jwt=$(kubectl -n <ns> create token
     <ns>-minio-tenant-kes)` then `vault kv put secret/<ns>/minio-kes/root-key/probe x=1`.
   - Not a cause: the `MINIO_KMS_SECRET_KEY_FILE=kms_master_key` env in the MinIO process is a
     harmless MinIO-Operator default present on working sites too; and the `sidecar` container on
     the pod is `minio/operator-sidecar` (the operator's own), **not** Istio.
4. **`key with given key ID does not exist`.** The KMS root key was never created — `mc encrypt
   set` does NOT create it. **Fix:** `mc admin kms key create l <ns>-minio-key`, then
   `mc encrypt set sse-kms <ns>-minio-key l/<ns>`. (The activate hook now does this automatically.)

### 4. Shared cluster resources (one-time per cluster, already present in prod)
ESO ClusterSecretStores (`vault-backend` read, `vault-pushwriter` write, `kubernetes-token-auth`),
cert-manager ClusterIssuer (`apps-general-signer`), Traefik, Velero + the `idrive-e2` BSL, the
MinIO operator + DirectPV, the `letsencrypt-…-tls` secret, and — for at-rest encryption — the
`glerp-minio-kes` Vault policy/role (§3b), plus the Longhorn LUKS prerequisites: the
`longhorn-crypto` Secret in `longhorn-system` (key `CRYPTO_KEY_VALUE`) and the encrypted
StorageClasses `longhorn-crypto-mariadb-rwo` / `longhorn-crypto-rwm` that the DB and shared-asset
volumes bind to. The chart consumes all of these; it does not install them. See
`docs/DATA-ENCRYPTION.md` and `docs/ENCRYPTION-ARCHITECTURE.md`.

## Install

```bash
helm install <tenant> green-llama/glerp -n <tenant> \
  --set tenant.enabled=true \
  --set tenant.domain=<domain> \                 # e.g. dev.greenllama.tech
  --set tenant.externalDnsTarget=pec.<domain> \  # optional external-dns target
  --set siteName=<tenant>.<domain>
```
`mariadb-sts` is the default DB (official mariadb image, root password from the Vault-synced
`<tenant>-mariadb-root` secret). Cache/queue default to Valkey.

## Upgrades (idempotent, data-safe)

`helm upgrade` (or Rancher "Upgrade" to a newer chart version — e.g. after a new custom-app
release bumps `image.tag`) is safe on a running tenant:
- A `pre-upgrade` hook verifies the DB is reachable and **aborts the upgrade** if not.
- The create-site job detects the existing site and **never** recreates it or runs `--force`
  (even if `jobs.createSite.forceCreate=true` is set — it's refused on an existing site).
  It installs only apps not yet present, then runs `bench migrate`. **All customer data is
  retained.**

> **Timeout on cold nodes:** the `pre-upgrade` hook Job (and the create-site Job) must pull
> the ~850 MB glerp image before running. On a node that hasn't pulled the new tag yet this
> can take several minutes and **exceed Helm's default `--timeout`, failing the upgrade** even
> though the hook succeeds. Use a generous timeout on first-pull upgrades
> (`helm upgrade ... --timeout 15m`, or set the equivalent in Rancher), and/or pre-pull the
> image to the nodes. A retry once the image is cached completes quickly.

## ZAP scan label (opt-in, ONE site per cluster)

The `glerp.io/private-registry: "true"` namespace label (for the security ZAP scan) is only
wanted on the single scanned site per cluster (backuptest in dev, greenllama in prod), so it
is **not** applied by default. When you do want it, label the namespace directly:
```bash
kubectl label namespace <tenant> glerp.io/private-registry=true --overwrite
```
(`tenant.zapScanLabel.enabled` is reserved as documentation of intent; the label is applied
out-of-band because the chart does not own the namespace.)

## Dev/test without the tenant systems

For an isolated namespace that lacks Vault/cert-manager/MinIO (e.g. `glerp-ci`), set
`tenant.enabled=false` and use a chart-generated DB root secret — see
`values.glerp-ci-test.yaml`.
