{{/* Green Llama-managed Gemini (Vertex AI via Workload Identity Federation). */}}

{{- define "intake.vertexEnv" -}}
{{- if .Values.vertex.enabled }}
env:
  - name: VERTEX_PROJECT
    value: {{ .Values.vertex.project | quote }}
  - name: VERTEX_LOCATION
    value: {{ .Values.vertex.location | quote }}
  - name: GOOGLE_APPLICATION_CREDENTIALS
    value: /etc/gcp/gcp-cred-config.json
{{- end }}
{{- end }}

{{- define "intake.vertexMounts" -}}
{{- if .Values.vertex.enabled }}
- name: gcp-ksa
  mountPath: /var/run/secrets/tokens/gcp-ksa
  readOnly: true
- name: gcp-cred-config
  mountPath: /etc/gcp
  readOnly: true
{{- end }}
{{- end }}

{{- define "intake.vertexVolumes" -}}
{{- if .Values.vertex.enabled }}
- name: gcp-ksa
  projected:
    sources:
      - serviceAccountToken:
          path: token
          audience: {{ (fromJson .Values.vertex.credentialConfig).audience | quote }}
          expirationSeconds: {{ .Values.vertex.tokenExpirationSeconds }}
- name: gcp-cred-config
  configMap:
    name: intake-gcp-cred-config
{{- end }}
{{- end }}

{{- define "intake.vertexChecksum" -}}
{{- if .Values.vertex.enabled }}
checksum/gcp-cred-config: {{ .Values.vertex.credentialConfig | sha256sum }}
{{- end }}
{{- end }}
