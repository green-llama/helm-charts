{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "erpnext.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "erpnext.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- $name := default .Chart.Name .Values.nameOverride -}}
{{- if contains $name .Release.Name -}}
{{- .Release.Name | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "erpnext.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Common labels
*/}}
{{- define "erpnext.labels" -}}
helm.sh/chart: {{ include "erpnext.chart" . }}
{{ include "erpnext.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end -}}

{{/*
Selector labels
*/}}
{{- define "erpnext.selectorLabels" -}}
app.kubernetes.io/name: {{ include "erpnext.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/*
Create the name of the service account to use
*/}}
{{- define "erpnext.serviceAccountName" -}}
{{- $defaultName := printf "%s-sa" .Release.Namespace -}}
{{- if .Values.serviceAccount.create -}}
{{ default $defaultName .Values.serviceAccount.name }}
{{- else -}}
{{ default "default" .Values.serviceAccount.name }}
{{- end -}}
{{- end -}}

{{/*
Create redis host name
*/}}
{{- define "redis.fullname" -}}
{{- printf "%s-%s" .Release.Name "redis" | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Gets the mariadb host name
*/}}
{{- define "erpnext.mariadbHost" -}}
{{ .Values.mariadbHost }}
{{- end -}}

{{/*
Gets the redis socketio host name
*/}}
{{- define "erpnext.redisSocketIOHost" -}}
{{ .Values.redisSocketIOHost }}
{{- end -}}

{{/*
Gets the redis queue host name
*/}}
{{- define "erpnext.redisQueueHost" -}}
{{ .Values.redisQueueHost }}
{{- end -}}

{{/*
Gets the redis cache host name
*/}}
{{- define "erpnext.redisCacheHost" -}}
{{ .Values.redisCacheHost }}
{{- end -}}

{{/*
Tenant name = the release namespace (one tenant per namespace).
*/}}
{{- define "glerp.tenant" -}}
{{- .Release.Namespace -}}
{{- end -}}

{{/*
Tenant domain: tenant.domain, else top-level domain. Required when tenant.enabled.
*/}}
{{- define "glerp.tenantDomain" -}}
{{- $d := .Values.tenant.domain | default .Values.domain -}}
{{- $d = required "tenant.enabled requires tenant.domain (or .Values.domain)" $d -}}
{{/* Fail fast on a malformed domain (e.g. a comma/space typo like "dev,greenllama.tech").
     Left unchecked it flows into MINIO_BROWSER_REDIRECT_URL and MinIO crash-loops at boot with
     "FATAL Invalid MINIO_BROWSER_REDIRECT_URL: invalid hostname". A valid DNS domain is dot-
     separated labels of [a-z0-9-]; catch the common typos here with a clear message. */}}
{{- if not (regexMatch "^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$" $d) -}}
{{- fail (printf "invalid domain %q: must be a dot-separated DNS name (lowercase letters, digits, hyphens) with no commas, spaces, or underscores — e.g. dev.greenllama.tech" $d) -}}
{{- end -}}
{{- $d -}}
{{- end -}}

{{/*
Tenant FQDN = <namespace>.<domain>
*/}}
{{- define "glerp.tenantFqdn" -}}
{{- printf "%s.%s" .Release.Namespace (include "glerp.tenantDomain" .) -}}
{{- end -}}

{{/*
Frappe site name for this release. Precedence:
  1. jobs.createSite.siteName  (explicit per-install override)
  2. siteName                  (explicit chart-level override)
  3. <namespace>.<domain>      (Green Llama convention — derived when a domain is set)
  4. <namespace>               (last resort so a bare dev install still gets a name)
Never empty, so the create-site job no longer hard-fails on a blank siteName.
*/}}
{{- define "glerp.siteName" -}}
{{- $explicit := .Values.jobs.createSite.siteName | default .Values.siteName -}}
{{- if $explicit -}}
{{- $explicit -}}
{{- else -}}
{{- $d := .Values.tenant.domain | default .Values.domain -}}
{{- if $d -}}
{{- printf "%s.%s" .Release.Namespace $d -}}
{{- else -}}
{{- .Release.Namespace -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/*
Public URL for the tenant. Precedence:
  1. tenant.monitoringProbe.publicUrl (full override)
  2. https://<fqdn>[:externalPort]
*/}}
{{- define "glerp.tenantPublicUrl" -}}
{{- $mp := .Values.tenant.monitoringProbe | default dict -}}
{{- if (get $mp "publicUrl") -}}
{{- get $mp "publicUrl" -}}
{{- else if .Values.tenant.externalPort -}}
{{- printf "https://%s:%v" (include "glerp.tenantFqdn" .) .Values.tenant.externalPort -}}
{{- else -}}
{{- printf "https://%s" (include "glerp.tenantFqdn" .) -}}
{{- end -}}
{{- end -}}

{{/*
Resolve mariadb-sts root password secret name. Precedence:
  1. explicit mariadb-sts.existingSecret.name
  2. tenant mode (no explicit name): the Vault-synced "<namespace>-mariadb-root" secret
  3. chart-managed generated secret: "<fullname>"
*/}}
{{- define "glerp.mariadbRootSecretName" -}}
{{- $m := (index .Values "mariadb-sts") | default dict -}}
{{- $existing := (get $m "existingSecret") | default dict -}}
{{- if (get $existing "name") -}}
{{- get $existing "name" -}}
{{- else if (get $m "generateRootSecret") -}}
{{- /* chart-generated secret (dev/test) always lives at <fullname> */ -}}
{{- include "erpnext.fullname" . -}}
{{- else if and .Values.tenant .Values.tenant.enabled -}}
{{- printf "%s-mariadb-root" .Release.Namespace -}}
{{- else -}}
{{- include "erpnext.fullname" . -}}
{{- end -}}
{{- end -}}

{{/*
Resolve mariadb-sts root password secret key.
*/}}
{{- define "glerp.mariadbRootSecretKey" -}}
{{- $m := (index .Values "mariadb-sts") | default dict -}}
{{- $existing := (get $m "existingSecret") | default dict -}}
{{- default "mariadb-root-password" (get $existing "key") -}}
{{- end -}}

{{/*
Render one MinIO Tenant pool entry. Context (dict): name, spec (this pool's overrides, may be
empty), defaults (tenant.minio, for servers/volumesPerServer/volumeSize/storageClass fallback).
Used for both the uniform base pools and tenant.minio.extraPools entries so the two loops in
minio-tenant.yaml can't drift out of sync (mesh-exclusion labels, security contexts, etc.).
*/}}
{{- define "glerp.minioPool" -}}
{{- $spec := .spec | default dict -}}
{{- $defaults := .defaults | default dict -}}
- name: {{ .name }}
  servers: {{ $spec.servers | default $defaults.servers | default 2 }}
  volumesPerServer: {{ $spec.volumesPerServer | default $defaults.volumesPerServer | default 2 }}
  # Keep the service mesh OFF the MinIO data-plane pods: the mesh is reserved for sensitive
  # traffic only, not the high-throughput S3 object path (avoids Envoy latency/overhead), and
  # this matches production, where the MinIO pods run un-meshed. The KES pod DOES stay meshed
  # (see .spec.kes.labels in minio-tenant.yaml) so its Vault hop is protected. This label is a
  # no-op on clusters where sidecar injection is already default-off; it is a guard so that a
  # cluster which default-enables injection can never wrap these pods in an Envoy.
  labels:
    sidecar.istio.io/inject: "false"
  volumeClaimTemplate:
    metadata:
      name: data
    spec:
      accessModes:
        - ReadWriteOnce
      storageClassName: {{ $spec.storageClass | default $defaults.storageClass | default "directpv-min-io" }}
      resources:
        requests:
          # NOTE: MinIO Operator treats this as immutable once the pool exists — for an
          # existing pool, a size mismatch against its live PVCs fails/is rejected on upgrade,
          # not silently resized. Grow capacity via tenant.minio.extraPools (a new pool),
          # never by editing an already-created pool's size here.
          storage: {{ $spec.volumeSize | default $defaults.volumeSize | default "3Gi" }}
  securityContext:
    fsGroup: 1000
  containerSecurityContext:
    runAsUser: 1000
    runAsGroup: 1000
    runAsNonRoot: true
    allowPrivilegeEscalation: false
{{- end -}}

{{/*
Make sites/apps.txt match the apps in this image (image-apps.txt, else the apps/ dirs), before any
bench command. Frappe decides which installed apps are "on the bench" from sites/apps.txt
(frappe.get_all_apps), NOT from what's importable:
- a stale entry for an app whose code is gone makes bench import it and crash
  ("No module named ...");
- a MISSING entry for an app that is installed and shipped makes Frappe skip it, so anything that
  touches its DocTypes fails ("Module <X> not found").
Listing an app that's shipped but not installed on the site is harmless. The site's data and
installed-apps list are untouched. One line, so it also works inside a folded (>) scalar.
*/}}
{{- define "glerp.reconcileAppsTxt" -}}
python -c 'import os; p="sites/apps.txt"; img=[l.strip() for l in open("image-apps.txt") if l.strip()] if os.path.exists("image-apps.txt") else ["frappe"]+sorted(d for d in os.listdir("apps") if d!="frappe" and os.path.isdir("apps/"+d)); cur=[l.strip() for l in open(p) if l.strip()] if os.path.exists(p) else []; new=img+[a for a in cur if a not in img and os.path.isdir("apps/"+a)]; added=[a for a in new if a not in cur]; gone=[a for a in cur if a not in new]; (added or gone) and open(p,"w").write("\n".join(new)+"\n"); print("apps.txt: added "+(", ".join(added) or "-")+"; removed "+(", ".join(gone) or "-") if (added or gone) else "apps.txt: matches this image")'
{{- end -}}

{{/*
Drop Frappe's cached app lists and hooks from the Redis cache. Frappe caches which apps are on the
bench ("all_apps"), the installed apps and the loaded hooks. After an app's code is removed from the
image, those cached copies still name it, so bench keeps importing it, and `bench clear-cache` can't
help: it loads every app's hooks first and crashes the same way. These keys are rebuilt on demand;
sessions and user caches are untouched. Never fails the job. One line, for folded (>) scalars.
*/}}
{{- define "glerp.clearAppCache" -}}
./env/bin/python -c 'import json,redis; u=json.load(open("sites/common_site_config.json")).get("redis_cache"); r=redis.from_url(u) if u else None; names=("all_apps","installed_apps","app_hooks","app_modules","installed_app_modules","module_app","module_installed_app","scheduler_events"); ks=[k for n in names for k in r.scan_iter(match="*|"+n, count=1000)] if r else []; ks and r.delete(*ks); print("redis cache: cleared "+str(len(ks))+" cached app-list/hooks key(s)")' || echo "redis cache: could not clear the cached app lists (continuing)"
{{- end -}}

{{/*
Set the site's host_name so Frappe builds https:// URLs (callbacks, email, print links) with the
external port: https://${SITE_NAME}[:tenant.externalPort]. Blank or 443 adds no port.
Behind TLS-terminating Traefik, get_url() otherwise falls back to http://<site>.
Sets it when unset, and when it is still the chart's own portless default (https://${SITE_NAME})
but a non-443 port is configured. Any other value (custom domain or port) is left as-is.
Multi-line: include with nindent inside a literal (|) block.
*/}}
{{- define "glerp.ensureHostName" -}}
_port="{{ default "" .Values.tenant.externalPort | toString | trim }}"
_want="https://${SITE_NAME}"
if [ -n "${_port}" ] && [ "${_port}" != "443" ]; then _want="${_want}:${_port}"; fi
_cur="$(python -c 'import json,os,sys; c=json.load(open(os.path.join("sites",sys.argv[1],"site_config.json"))); print(c.get("host_name") or "")' "${SITE_NAME}" 2>/dev/null || true)"
if [ -z "${_cur}" ] || { [ "${_cur}" = "https://${SITE_NAME}" ] && [ "${_cur}" != "${_want}" ]; }; then
    echo "host_name for ${SITE_NAME}: '${_cur:-unset}' -> ${_want}";
    bench --site "${SITE_NAME}" set-config host_name "${_want}";
else
    echo "host_name already set for ${SITE_NAME} (${_cur}) -> leaving as-is";
fi
{{- end -}}

{{/*
NEW sites only: set System Settings time_zone to jobs.createSite.timeZone right after bench new-site,
before any other app is installed. Without it Frappe stamps the jobs it creates in its default zone
(Asia/Kolkata), so Scheduled Job Types that have never run look as if they ran hours in the future
and don't start until then. Job types new-site already created with a future timestamp get
last_execution = now. The setup wizard can still change the zone. Blank timeZone skips this.
Never fails the job. Multi-line: include with nindent inside a literal (|) block.
*/}}
{{- define "glerp.setSiteTimezone" -}}
{{- if .Values.jobs.createSite.timeZone }}
/home/frappe/frappe-bench/env/bin/python -W ignore - "${SITE_NAME}" "{{ .Values.jobs.createSite.timeZone }}" <<'GLERP_TZ_PY' || echo "WARNING: could not set the site time zone (continuing)"
import os, sys
from zoneinfo import ZoneInfo

site, tz = sys.argv[1], sys.argv[2]
ZoneInfo(tz)  # unknown zone -> error, nothing changed
os.chdir("/home/frappe/frappe-bench/sites")
import frappe

frappe.init(site, sites_path=".")
frappe.connect()
from frappe.core.doctype.system_settings.system_settings import clear_system_settings_cache

# What System Settings.on_update does for this field, without re-validating the whole form.
frappe.db.set_single_value("System Settings", "time_zone", tz)
frappe.db.set_default("time_zone", tz)
frappe.db.commit()
clear_system_settings_cache()
frappe.local.system_settings = None
now = frappe.utils.now_datetime()
future = frappe.db.sql_list(
    "select name from `tabScheduled Job Type` where last_execution is null and creation > %s", now
)
for name in future:
    frappe.db.set_value("Scheduled Job Type", name, "last_execution", now, update_modified=False)
frappe.db.commit()
print(f"time zone: {tz}; reset last run on {len(future)} future-dated scheduled job(s)")
frappe.destroy()
GLERP_TZ_PY
{{- end }}
{{- end -}}

