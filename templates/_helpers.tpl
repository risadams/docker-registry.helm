{{/* vim: set filetype=mustache: */}}
{{/*
Expand the name of the chart.
*/}}
{{- define "docker-registry.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
*/}}
{{- define "docker-registry.fullname" -}}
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
Resolve the namespace for the chart's namespaced objects. An explicit
`.Values.namespace` wins; otherwise the release namespace is used. Centralised so
the fallback rule lives in one place instead of being repeated in every manifest.
*/}}
{{- define "docker-registry.namespace" -}}
{{- .Values.namespace | default .Release.Namespace -}}
{{- end -}}

{{/*
Resolve the metrics/debug port the registry listens on, parsed from
`configData.http.debug.addr` (e.g. ":5001" -> "5001"), falling back to
`metrics.port` when the address carries no explicit port. Single source for the
container port and the Service targetPort so the two cannot drift.
*/}}
{{- define "docker-registry.metricsPort" -}}
{{- $addr := .Values.configData.http.debug.addr | default "" -}}
{{- (split ":" $addr)._1 | default (.Values.metrics.port | toString) -}}
{{- end -}}

{{/*
Common selector labels. These are immutable on Deployments/StatefulSets, so they
must remain stable across releases (app + release only).
*/}}
{{- define "docker-registry.match-labels" -}}
app: {{ template "docker-registry.name" . }}
release: {{ .Release.Name }}
{{- end -}}

{{/*
Labels for the garbage-collection pods. They must NOT satisfy
docker-registry.match-labels: the Service, PodDisruptionBudget and PodMonitor
select on those, and a garbage-collection pod does not serve the registry API.
The base name is truncated so the suffix always survives the 63-character limit.
*/}}
{{- define "docker-registry.garbageCollect.podLabels" -}}
app: {{ include "docker-registry.name" . | trunc 45 | trimSuffix "-" }}-garbage-collector
release: {{ .Release.Name }}
{{- end -}}

{{/*
Common labels. Combines the stable selector labels with chart metadata and the
labels recommended by Kubernetes and Helm best practices.
*/}}
{{- define "docker-registry.labels" -}}
{{ include "docker-registry.match-labels" . }}
chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
heritage: {{ .Release.Service }}
helm.sh/chart: {{ .Chart.Name }}-{{ .Chart.Version | replace "+" "_" }}
app.kubernetes.io/name: {{ template "docker-registry.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end -}}

{{/*
Common labels merged with a caller-supplied label map, with the caller's labels
taking precedence. Use this anywhere user-provided labels (e.g.
.Values.service.labels) are combined with the chart labels, so an overridden key
such as "release" collapses to a single map entry instead of emitting a
duplicate YAML key.

Usage: {{ include "docker-registry.labels.merged" (dict "ctx" . "extra" .Values.service.labels) | nindent 4 }}
*/}}
{{- define "docker-registry.labels.merged" -}}
{{- $base := fromYaml (include "docker-registry.labels" .ctx) -}}
{{- $extra := .extra | default dict -}}
{{- toYaml (merge (deepCopy $extra) $base) -}}
{{- end -}}

{{/*
Resolve the name of the Secret to use. When existingSecret is set, the chart
references that Secret instead of creating its own.
*/}}
{{- define "docker-registry.secretName" -}}
{{- if .Values.existingSecret -}}
{{- .Values.existingSecret -}}
{{- else -}}
{{- template "docker-registry.fullname" . }}-secret
{{- end -}}
{{- end -}}

{{/*
Whether htpasswd authentication is on: "true" or an empty string. The chart
cannot see inside an existing Secret at render time, so relying on its
`htpasswd` key has to be stated explicitly.
*/}}
{{- define "docker-registry.htpasswdEnabled" -}}
{{- if .Values.secrets.htpasswd -}}
true
{{- else if .Values.secrets.htpasswdFromExistingSecret -}}
{{- if not .Values.existingSecret -}}
{{- fail "secrets.htpasswdFromExistingSecret requires existingSecret to be set" -}}
{{- end -}}
true
{{- end -}}
{{- end -}}

{{/*
Render a probe block. The default probes the registry's HTTP(S) port on /; an
explicit override value (e.g. .Values.livenessProbe) replaces the body entirely.
Shared by the livenessProbe and readinessProbe helpers below.
Usage: {{ include "docker-registry.probe" (dict "ctx" . "name" "livenessProbe" "override" .Values.livenessProbe) }}
*/}}
{{- define "docker-registry.probe" -}}
{{ .name }}:
{{- if .override }}
{{ .override | toYaml | indent 2 }}
{{- else }}
  httpGet:
{{- if (include "docker-registry.tlsSecretName" .ctx) }}
    scheme: HTTPS
{{- end }}
    path: /
    port: 5000
{{- end -}}
{{- end -}}

{{/*
Create a livenessProbe. Allow the default to be completely overridden by an
optional .Values.livenessProbe, while retaining the original probe logic.
*/}}
{{- define "docker-registry.livenessProbe" -}}
{{- include "docker-registry.probe" (dict "ctx" . "name" "livenessProbe" "override" .Values.livenessProbe) -}}
{{- end -}}

{{/*
Create a readinessProbe. Allow the default to be completely overridden by an
optional .Values.readinessProbe, while retaining the original probe logic.
*/}}
{{- define "docker-registry.readinessProbe" -}}
{{- include "docker-registry.probe" (dict "ctx" . "name" "readinessProbe" "override" .Values.readinessProbe) -}}
{{- end -}}

{{/*
Resolve the TLS Secret name to serve HTTPS, or empty string when TLS is off.
Precedence: an explicit existing Secret (`tlsSecretName`) wins; otherwise, when
both `tls.crt` and `tls.key` are provided the chart creates `<fullname>-tls`
(see tls-secret.yaml) and uses that. Returning a string means this helper also
works as the "is TLS enabled?" check in an `if`.
*/}}
{{- define "docker-registry.tlsSecretName" -}}
{{- if .Values.tlsSecretName -}}
{{- .Values.tlsSecretName -}}
{{- else if and .Values.tls .Values.tls.crt .Values.tls.key -}}
{{- printf "%s-tls" (include "docker-registry.fullname" .) -}}
{{- end -}}
{{- end -}}

{{- define "docker-registry.envs" -}}
- name: REGISTRY_HTTP_SECRET
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: haSharedSecret

{{- if (include "docker-registry.htpasswdEnabled" .) }}
- name: REGISTRY_AUTH
  value: "htpasswd"
- name: REGISTRY_AUTH_HTPASSWD_REALM
  value: "Registry Realm"
- name: REGISTRY_AUTH_HTPASSWD_PATH
  value: "/auth/htpasswd"
{{- end }}

{{- if (include "docker-registry.tlsSecretName" .) }}
- name: REGISTRY_HTTP_TLS_CERTIFICATE
  value: /etc/ssl/docker/tls.crt
- name: REGISTRY_HTTP_TLS_KEY
  value: /etc/ssl/docker/tls.key
{{- end -}}

{{- if eq .Values.storage "filesystem" }}
- name: REGISTRY_STORAGE_FILESYSTEM_ROOTDIRECTORY
  value: "/var/lib/registry"
{{- else if eq .Values.storage "azure" }}
- name: REGISTRY_STORAGE_AZURE_ACCOUNTNAME
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: azureAccountName
- name: REGISTRY_STORAGE_AZURE_ACCOUNTKEY
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: azureAccountKey
- name: REGISTRY_STORAGE_AZURE_CONTAINER
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: azureContainer
{{- /*
  Registry 3.x refuses to start without a credentials type. The chart only wires
  an account key, so default to shared_key, unless the user already chose a type
  in configData or extraEnvVars (a duplicate env entry breaks server-side apply).
*/}}
{{- $azureTypeSet := dig "storage" "azure" "credentials" "type" "" .Values.configData }}
{{- range .Values.extraEnvVars }}
{{- if eq .name "REGISTRY_STORAGE_AZURE_CREDENTIALS_TYPE" }}
{{- $azureTypeSet = true }}
{{- end }}
{{- end }}
{{- if not $azureTypeSet }}
- name: REGISTRY_STORAGE_AZURE_CREDENTIALS_TYPE
  value: "shared_key"
{{- end }}
{{- else if eq .Values.storage "s3" }}
- name: REGISTRY_STORAGE_S3_REGION
  value: {{ required ".Values.s3.region is required" .Values.s3.region | quote }}
- name: REGISTRY_STORAGE_S3_BUCKET
  value: {{ required ".Values.s3.bucket is required" .Values.s3.bucket | quote }}
{{- /*
  Only wire S3 credential env vars when credentials are actually configured.
  Guard .Values.secrets.s3 itself first: when relying on an EC2/IRSA instance
  profile, secrets.s3 is unset and dereferencing its keys would be a nil pointer.
*/}}
{{- $s3secrets := .Values.secrets.s3 | default dict }}
{{- if or (and $s3secrets.secretKey $s3secrets.accessKey) $s3secrets.secretRef }}
- name: REGISTRY_STORAGE_S3_ACCESSKEY
  valueFrom:
    secretKeyRef:
      name: {{ if $s3secrets.secretRef }}{{ $s3secrets.secretRef }}{{ else }}{{ template "docker-registry.secretName" . }}{{ end }}
      key: s3AccessKey
- name: REGISTRY_STORAGE_S3_SECRETKEY
  valueFrom:
    secretKeyRef:
      name: {{ if $s3secrets.secretRef }}{{ $s3secrets.secretRef }}{{ else }}{{ template "docker-registry.secretName" . }}{{ end }}
      key: s3SecretKey
{{- end -}}

{{- if .Values.s3.regionEndpoint }}
- name: REGISTRY_STORAGE_S3_REGIONENDPOINT
  value: {{ .Values.s3.regionEndpoint | quote }}
{{- end -}}

{{- if .Values.s3.rootdirectory }}
- name: REGISTRY_STORAGE_S3_ROOTDIRECTORY
  value: {{ .Values.s3.rootdirectory | quote }}
{{- end -}}

{{- if .Values.s3.encrypt }}
- name: REGISTRY_STORAGE_S3_ENCRYPT
  value: {{ .Values.s3.encrypt | quote }}
{{- end -}}

{{- /* The registry defaults to secure=true, so an explicit false must be passed on. */}}
{{- if not (kindIs "invalid" .Values.s3.secure) }}
- name: REGISTRY_STORAGE_S3_SECURE
  value: {{ .Values.s3.secure | quote }}
{{- end -}}

{{- if .Values.s3.forcepathstyle }}
- name: REGISTRY_STORAGE_S3_FORCEPATHSTYLE
  value: {{ .Values.s3.forcepathstyle | quote }}
{{- end -}}

{{- if .Values.s3.skipverify }}
- name: REGISTRY_STORAGE_S3_SKIPVERIFY
  value: {{ .Values.s3.skipverify | quote }}
{{- end -}}

{{- else if eq .Values.storage "swift" }}
{{- if regexMatch "^v?3([.@-]|$)" (toString .Values.image.tag) }}
{{- fail (printf "storage: swift needs a 2.x registry image: the Swift driver was removed in registry 3.x (image.tag is %v). Set image.tag to a 2.x release and configPath to /etc/docker/registry, or use another storage backend." .Values.image.tag) }}
{{- end }}
- name: REGISTRY_STORAGE_SWIFT_AUTHURL
  value: {{ required ".Values.swift.authurl is required" .Values.swift.authurl }}
- name: REGISTRY_STORAGE_SWIFT_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: swiftUsername
- name: REGISTRY_STORAGE_SWIFT_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ template "docker-registry.secretName" . }}
      key: swiftPassword
- name: REGISTRY_STORAGE_SWIFT_CONTAINER
  value: {{ required ".Values.swift.container is required" .Values.swift.container }}
{{- end -}}

{{- if .Values.proxy.enabled }}
- name: REGISTRY_PROXY_REMOTEURL
  value: {{ required ".Values.proxy.remoteurl is required" .Values.proxy.remoteurl }}
- name: REGISTRY_PROXY_USERNAME
  valueFrom:
    secretKeyRef:
      name: {{ if .Values.proxy.secretRef }}{{ .Values.proxy.secretRef }}{{ else }}{{ template "docker-registry.secretName" . }}{{ end }}
      key: proxyUsername
- name: REGISTRY_PROXY_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ if .Values.proxy.secretRef }}{{ .Values.proxy.secretRef }}{{ else }}{{ template "docker-registry.secretName" . }}{{ end }}
      key: proxyPassword
{{- end -}}

{{- if .Values.persistence.deleteEnabled }}
- name: REGISTRY_STORAGE_DELETE_ENABLED
  value: "true"
{{- end -}}

{{- /*
  Redis blob descriptor cache. The non-secret redis connection settings come
  from `configData.redis` (rendered into config.yml); the password is injected
  from a Secret here so it never lands in the ConfigMap.
*/}}
{{- if .Values.redis.password }}
- name: REGISTRY_REDIS_PASSWORD
  valueFrom:
    secretKeyRef:
      name: {{ if .Values.redis.secretRef }}{{ .Values.redis.secretRef }}{{ else }}{{ template "docker-registry.secretName" . }}{{ end }}
      key: redisPassword
{{- end -}}

{{- with .Values.extraEnvVars }}
{{ toYaml . }}
{{- end -}}

{{- end -}}

{{- define "docker-registry.volumeMounts" -}}
- name: "{{ template "docker-registry.fullname" . }}-config"
  mountPath: {{ .Values.configPath }}

{{- if (include "docker-registry.htpasswdEnabled" .) }}
- name: auth
  mountPath: /auth
  readOnly: true
{{- end }}

{{- if eq .Values.storage "filesystem" }}
- name: data
  mountPath: /var/lib/registry/
{{- end }}

{{- if (include "docker-registry.tlsSecretName" .) }}
- mountPath: /etc/ssl/docker
  name: tls-cert
  readOnly: true
{{- end }}

{{- with .Values.extraVolumeMounts }}
{{ toYaml . }}
{{- end }}

{{- end -}}

{{- define "docker-registry.volumes" -}}
- name: {{ template "docker-registry.fullname" . }}-config
  configMap:
    name: {{ template "docker-registry.fullname" . }}-config

{{- if (include "docker-registry.htpasswdEnabled" .) }}
- name: auth
  secret:
    secretName: {{ template "docker-registry.secretName" . }}
    items:
    - key: htpasswd
      path: htpasswd
{{- end }}

{{- /*
  A StatefulSet with persistence gets its "data" volume from volumeClaimTemplates,
  so it must not be declared here. Without persistence there is no template and
  the pod still needs the emptyDir.
*/}}
{{- if (and (eq .Values.storage "filesystem") (not (and .Values.useStatefulSet .Values.persistence.enabled))) }}
- name: data
  {{- if .Values.persistence.enabled }}
  persistentVolumeClaim:
    claimName: {{ if .Values.persistence.existingClaim }}{{ tpl .Values.persistence.existingClaim . }}{{- else }}{{ template "docker-registry.fullname" . }}{{- end }}
  {{- else }}
  emptyDir:
    sizeLimit: {{ .Values.emptydir.size }}
  {{- end -}}
{{- end }}

{{- if (include "docker-registry.tlsSecretName" .) }}
- name: tls-cert
  secret:
    secretName: {{ include "docker-registry.tlsSecretName" . }}
{{- end }}

{{- with .Values.extraVolumes }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/*
The pod template (`spec.template`) shared by the Deployment and the StatefulSet.
These two workloads differ only in kind and a few spec-level fields (strategy vs
serviceName/updateStrategy, and the StatefulSet's volumeClaimTemplates); the pod
template itself is identical, so it lives here as the single source. The body is
emitted at the same indentation it had inline, so callers write `template:` then
`{{- include "docker-registry.podTemplate" . }}` with no extra indent.
*/}}
{{- define "docker-registry.podTemplate" }}
    metadata:
      labels:
        {{- include "docker-registry.match-labels" . | nindent 8 }}
        {{- with .Values.podLabels }}
        {{ toYaml . | nindent 8 }}
        {{- end }}
      annotations:
        checksum/config: {{ include (print $.Template.BasePath "/configmap.yaml") . | sha256sum }}
        {{- if not .Values.existingSecret }}
        checksum/secret: {{ include (print $.Template.BasePath "/secret.yaml") . | sha256sum }}
        {{- end }}
        {{- if .Values.podAnnotations }}
        {{ toYaml .Values.podAnnotations | nindent 8 }}
        {{- end }}
    spec:
      {{- if or (eq .Values.serviceAccount.create true) (ne .Values.serviceAccount.name "") }}
      serviceAccountName: {{ .Values.serviceAccount.name | default (include "docker-registry.fullname" .) }}
      {{- end }}
      automountServiceAccountToken: {{ .Values.automountServiceAccountToken }}
      {{- if .Values.imagePullSecrets }}
      imagePullSecrets: {{ toYaml .Values.imagePullSecrets | nindent 8 }}
      {{- end }}
      {{- if .Values.priorityClassName }}
      priorityClassName: "{{ .Values.priorityClassName }}"
      {{- end }}
      {{- if .Values.securityContext.enabled }}
      securityContext: {{ omit .Values.securityContext "enabled" | toYaml | nindent 8 }}
      {{- end }}
      {{- with .Values.initContainers }}
      initContainers:
        {{- toYaml . | nindent 8 }}
      {{- end }}
      containers:
        {{- with .Values.extraContainers }}
        {{- toYaml . | nindent 8 }}
        {{- end }}
        - name: {{ .Chart.Name }}
          image: "{{ .Values.image.repository }}:{{ .Values.image.tag }}"
          imagePullPolicy: {{ .Values.image.pullPolicy }}
          command:
          - /bin/registry
          - serve
          - {{ .Values.configPath }}/config.yml
          ports:
            - containerPort: 5000
            {{- if .Values.metrics.enabled }}
            - containerPort: {{ include "docker-registry.metricsPort" . }}
              name: http-metrics
              protocol: TCP
            {{- end }}
{{ include "docker-registry.livenessProbe" . | indent 10 }}
{{ include "docker-registry.readinessProbe" . | indent 10 }}
          resources: {{ toYaml .Values.resources | nindent 12 }}
          env: {{ include "docker-registry.envs" . | nindent 12 }}
          {{- if .Values.containerSecurityContext.enabled }}
          securityContext: {{ omit .Values.containerSecurityContext "enabled" | toYaml | nindent 12 }}
          {{- end }}
          volumeMounts: {{ include "docker-registry.volumeMounts" . | nindent 12 }}
      enableServiceLinks: {{ .Values.enableServiceLinks }}
      {{- if .Values.nodeSelector }}
      nodeSelector: {{ toYaml .Values.nodeSelector | nindent 8 }}
      {{- end }}
      {{- if .Values.topologySpreadConstraints }}
      topologySpreadConstraints: {{ toYaml .Values.topologySpreadConstraints | nindent 8 }}
      {{- end }}
      {{- if .Values.affinity }}
      affinity: {{ toYaml .Values.affinity | nindent 8 }}
      {{- end }}
      {{- if .Values.tolerations }}
      tolerations: {{ toYaml .Values.tolerations | nindent 8 }}
      {{- end }}
      volumes: {{ include "docker-registry.volumes" . | nindent 8 }}
{{- end }}
