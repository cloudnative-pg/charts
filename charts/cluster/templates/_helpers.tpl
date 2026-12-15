{{/*
Allow the release namespace to be overridden for multi-namespace deployments in combined charts
*/}}
{{- define "cluster.namespace" -}}
  {{- if .Values.namespaceOverride -}}
    {{- .Values.namespaceOverride -}}
  {{- else -}}
    {{- .Release.Namespace -}}
  {{- end -}}
{{- end -}}

{{/*
Expand the name of the chart.
*/}}
{{- define "cluster.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 63 chars because some Kubernetes name fields are limited to this (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
*/}}
{{- define "cluster.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "cluster.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "cluster.labels" -}}
helm.sh/chart: {{ include "cluster.chart" . }}
{{ include "cluster.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.cluster.additionalLabels }}
{{ toYaml . }}
{{- end }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "cluster.selectorLabels" -}}
app.kubernetes.io/name: {{ include "cluster.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: cloudnative-pg
{{- end }}

{{/*
DEPRECATED: whether to use the legacy `timescale/timescaledb-ha` operand image defaults.
Requires the explicit `timescaledb.useDeprecatedHAImage` opt-in and no custom image or image catalog.
*/}}
{{- define "cluster.useTimescaleDBHADefaults" -}}
{{- include "cluster.requireTimescaleDBValues" . -}}
{{ and (eq .Values.type "timescaledb") .Values.timescaledb.useDeprecatedHAImage .Values.imageCatalog.create (ne (include "cluster.usesCustomImage" .) "true") }}
{{- end -}}

{{/*
The `timescaledb` values section is missing when upgrading with `--reuse-values` from a chart release that predates
it. Other cluster types must keep rendering without it, while `type: timescaledb` gets an actionable error instead
of a nil pointer.
*/}}
{{- define "cluster.requireTimescaleDBValues" -}}
{{- if and (eq .Values.type "timescaledb") (not .Values.timescaledb) -}}
  {{- fail "type `timescaledb` requires the `timescaledb` values section, which is missing. This happens when upgrading with --reuse-values from a chart release that predates it: use --reset-then-reuse-values instead. Existing clusters running the `timescale/timescaledb-ha` image must also set timescaledb.useDeprecatedHAImage=true, see docs/TimescaleDB.md." -}}
{{- end -}}
{{- end -}}

{{/*
Whether the operand image is supplied by the user (`cluster.imageName` or an image catalog) rather than by the chart
*/}}
{{- define "cluster.usesCustomImage" -}}
{{ or (not (empty .Values.cluster.imageName)) (not (empty .Values.cluster.imageCatalogRef.name)) (and .Values.imageCatalog.create (not (empty .Values.imageCatalog.images))) }}
{{- end -}}

{{/*
Whether the chart adds the CNPG `timescaledb-oss` image volume extension to the cluster.
With the chart's default operand image it always does. With a user supplied operand image (which may already
contain TimescaleDB) only when asked to: `timescaledb.extension.fromCatalog` or `timescaledb.extension.image.reference`.
A user supplied `timescaledb-oss` entry in `cluster.postgresql.extensions` replaces the generated one.
*/}}
{{- define "cluster.useTimescaleDBExtension" -}}
{{- if ne .Values.type "timescaledb" -}}
false
{{- else -}}
{{- include "cluster.requireTimescaleDBValues" . -}}
{{- $ext := .Values.timescaledb.extension -}}
{{- $userEntry := eq (include "helpers.hasKeyValue" (list (.Values.cluster.postgresql.extensions | default list) (list (list "name" "timescaledb-oss")))) "true" -}}
{{ and (not .Values.timescaledb.useDeprecatedHAImage) $ext.enabled (not $userEntry) (or (ne (include "cluster.usesCustomImage" .) "true") $ext.fromCatalog (not (empty $ext.image.reference))) }}
{{- end -}}
{{- end -}}

{{/*
Where the `timescaledb-oss` extension image comes from:
* `reference`: `timescaledb.extension.image.reference`, which takes precedence
* `catalog`: the image catalog used by the cluster (`timescaledb.extension.fromCatalog`)
* `chart`: the reference composed by the chart from `version.timescaledb`, the PostgreSQL major and the distribution
*/}}
{{- define "cluster.timescaledbImageSource" -}}
{{- $ext := .Values.timescaledb.extension -}}
{{- if $ext.image.reference -}}reference{{- else if $ext.fromCatalog -}}catalog{{- else -}}chart{{- end -}}
{{- end -}}

{{/*
TimescaleDB version. When `version.timescaledb` is empty, defaults to the version of the
`timescaledb-oss` extension image, or to the last default of the deprecated `timescaledb-ha` path.
*/}}
{{- define "cluster.timescaledbVersion" -}}
  {{- if .Values.version.timescaledb -}}
    {{- .Values.version.timescaledb -}}
  {{- else if .Values.timescaledb.useDeprecatedHAImage -}}
    {{- "2.15" -}}
  {{- else -}}
    {{- "2.32.0" -}}
  {{- end -}}
{{- end -}}

{{/*
`.spec.postgresql.extensions`: the user supplied image volume extensions, preceded by `timescaledb-oss` when needed.
Note: the image volume extension is called `timescaledb-oss`, while the SQL extension
(`CREATE EXTENSION`, `shared_preload_libraries`) is called `timescaledb`.
*/}}
{{- define "cluster.extensions" -}}
  {{- $extensions := .Values.cluster.postgresql.extensions | default list -}}
  {{- if eq (include "cluster.useTimescaleDBExtension" .) "true" -}}
    {{- $entry := dict "name" "timescaledb-oss" -}}
    {{- /* With `catalog` the entry has no image: the operator resolves it from the image catalog */ -}}
    {{- if ne (include "cluster.timescaledbImageSource" .) "catalog" -}}
      {{- $default := printf "ghcr.io/cloudnative-pg/timescaledb-oss:%s-%s-%s" (include "cluster.timescaledbVersion" .) (include "cluster.postgresqlMajor" .) .Values.timescaledb.distribution -}}
      {{- $image := dict "reference" (.Values.timescaledb.extension.image.reference | default $default) -}}
      {{- with .Values.timescaledb.extension.image.pullPolicy -}}
        {{- $_ := set $image "pullPolicy" . -}}
      {{- end -}}
      {{- $_ := set $entry "image" $image -}}
    {{- end -}}
    {{- $extensions = prepend $extensions $entry -}}
  {{- end -}}
  {{- with $extensions -}}
    {{- toYaml . -}}
  {{- end -}}
{{- end -}}

{{/*
Fail early on unsupported TimescaleDB configurations
*/}}
{{- define "cluster.validateTimescaleDB" -}}
{{- /* The chart's default `minimal` operand image does not ship Barman Cloud: in-tree Barman never works on it */ -}}
{{- if and (eq .Values.type "timescaledb") (not .Values.timescaledb.useDeprecatedHAImage) (ne (include "cluster.usesCustomImage" .) "true") -}}
  {{- $hint := "The default `minimal` PostgreSQL image used by type `timescaledb` does not include Barman Cloud, so in-tree Barman cannot archive WAL, back up or restore. Use the Barman Cloud plugin instead (see docs/TimescaleDB.md), or supply an operand image that ships Barman Cloud via cluster.imageName or an image catalog." -}}
  {{- if and .Values.backups.enabled (eq .Values.backups.method "barmanObjectStore") -}}
    {{- fail (printf "backups.method is `barmanObjectStore`. %s Set backups.method=plugin and backups.pluginConfiguration.name=barman-cloud.cloudnative-pg.io." $hint) -}}
  {{- end -}}
  {{- if .Values.backups.enabled -}}
    {{- range .Values.backups.scheduledBackups -}}
      {{- if eq (.method | default "barmanObjectStore") "barmanObjectStore" -}}
        {{- fail (printf "backups.scheduledBackups entry %q uses method `barmanObjectStore` (the default of the chart's `daily-backup` entry). %s Set its method to `plugin` with pluginConfiguration.name=barman-cloud.cloudnative-pg.io." (toString .name) $hint) -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- if and (eq .Values.mode "recovery") (eq .Values.recovery.method "object_store") -}}
    {{- fail (printf "recovery.method is `object_store`, which restores with in-tree Barman. %s Set recovery.method=plugin and recovery.pluginConfiguration.name=barman-cloud.cloudnative-pg.io." $hint) -}}
  {{- end -}}
  {{- if and (eq .Values.mode "replica") (not (empty .Values.replica.origin.objectStore.provider)) -}}
    {{- fail (printf "replica.origin.objectStore uses in-tree Barman. %s Use replica.origin.pg_basebackup instead." $hint) -}}
  {{- end -}}
{{- end -}}
{{- if eq (include "cluster.useTimescaleDBExtension" .) "true" -}}
  {{- $source := include "cluster.timescaledbImageSource" . -}}
  {{- $major := include "cluster.postgresqlMajor" . | int -}}
  {{- $tsVersion := include "cluster.timescaledbVersion" . -}}
  {{- if lt $major 18 -}}
    {{- fail (printf "type `timescaledb` uses the CNPG `timescaledb-oss` image volume extension, which requires PostgreSQL 18 (version.postgresql is %q). Existing clusters running the deprecated `timescale/timescaledb-ha` image must NOT be switched in place: set timescaledb.useDeprecatedHAImage=true to keep them running and follow docs/TimescaleDB.md to migrate to a new cluster." (toString .Values.version.postgresql)) -}}
  {{- else if and (eq $source "chart") (ne $major 18) -}}
    {{- fail (printf "The `timescaledb-oss` extension image is only published for PostgreSQL 18 (version.postgresql is %q). For another major set timescaledb.extension.image.reference, or timescaledb.extension.fromCatalog with a catalog providing it." (toString .Values.version.postgresql)) -}}
  {{- else if and (eq $source "chart") (not (regexMatch "^[0-9]+\\.[0-9]+\\.[0-9]+$" $tsVersion)) -}}
    {{- if regexMatch "^[0-9]+\\.[0-9]+$" $tsVersion -}}
      {{- fail (printf "version.timescaledb is %q, the `major.minor` form of the deprecated `timescale/timescaledb-ha` image tags. If this is an existing cluster running that image, it must NOT be switched in place: do not change version.timescaledb, set timescaledb.useDeprecatedHAImage=true to keep it running and follow docs/TimescaleDB.md to migrate to a new cluster. For a new cluster, set version.timescaledb to the full version of the `timescaledb-oss` extension image, e.g. \"2.32.0\", or leave it empty." $tsVersion) -}}
    {{- end -}}
    {{- fail (printf "version.timescaledb must be the full version of the `timescaledb-oss` extension image, e.g. \"2.32.0\" (got %q)." $tsVersion) -}}
  {{- else if and (eq $source "catalog") (empty .Values.cluster.imageCatalogRef.name) (not (and .Values.imageCatalog.create .Values.imageCatalog.images)) -}}
    {{- fail "timescaledb.extension.fromCatalog requires an image catalog providing the `timescaledb-oss` extension: set cluster.imageCatalogRef or imageCatalog.images." -}}
  {{- end -}}
{{- end -}}
{{- end -}}

{{/*
Get the PostgreSQL major version from .Values.version.postgresql
*/}}
{{- define "cluster.postgresqlMajor" -}}
{{ index (regexSplit "\\." (toString .Values.version.postgresql) 2) 0 }}
{{- end -}}

{{/*
Cluster Image Name
If a custom imageName is available, use it, otherwise use the defaults based on the .Values.type
*/}}
{{- define "cluster.imageName" -}}
    {{- if .Values.cluster.imageName -}}
        {{- .Values.cluster.imageName -}}
    {{- else if eq .Values.type "postgresql" -}}
        {{- printf "ghcr.io/cloudnative-pg/postgresql:%s" .Values.version.postgresql -}}
    {{- else if eq .Values.type "postgis" -}}
        {{- printf "ghcr.io/cloudnative-pg/postgis:%s-%s" .Values.version.postgresql .Values.version.postgis -}}
    {{- else if eq .Values.type "timescaledb" -}}
        {{- printf "ghcr.io/cloudnative-pg/postgresql:%s-minimal-%s" (toString .Values.version.postgresql) .Values.timescaledb.distribution -}}
    {{- else -}}
        {{ fail "Invalid cluster type!" }}
    {{- end }}
{{- end -}}

{{/*
Cluster Image
If imageCatalogRef defined, use it, otherwise calculate ordinary imageName.
*/}}
{{- define "cluster.image" }}
{{- if .Values.cluster.imageCatalogRef.name }}
imageCatalogRef:
  apiGroup: postgresql.cnpg.io
  {{- toYaml .Values.cluster.imageCatalogRef | nindent 2 }}
  major: {{ include "cluster.postgresqlMajor" . }}
{{- else if and .Values.imageCatalog.create (not (empty .Values.imageCatalog.images )) }}
imageCatalogRef:
  apiGroup: postgresql.cnpg.io
  kind: ImageCatalog
  name: {{ include "cluster.fullname" . }}
  major: {{ include "cluster.postgresqlMajor" . }}
{{- else if eq (include "cluster.useTimescaleDBHADefaults" .) "true" -}}
imageCatalogRef:
  apiGroup: postgresql.cnpg.io
  kind: ImageCatalog
  name: {{ include "cluster.fullname" . }}-timescaledb-ha
  major: {{ include "cluster.postgresqlMajor" . }}
{{- else }}
imageName: {{ include "cluster.imageName" . }}
{{- end }}
{{- end }}

{{/*
Postgres UID
*/}}
{{- define "cluster.postgresUID" -}}
  {{- if ge (int .Values.cluster.postgresUID) 0 -}}
    {{- .Values.cluster.postgresUID }}
  {{- else if eq (include "cluster.useTimescaleDBHADefaults" .) "true" -}}
    {{- 1000 -}}
  {{- else -}}
    {{- 26 -}}
  {{- end -}}
{{- end -}}

{{/*
Postgres GID
*/}}
{{- define "cluster.postgresGID" -}}
  {{- if ge (int .Values.cluster.postgresGID) 0 -}}
    {{- .Values.cluster.postgresGID }}
  {{- else if eq (include "cluster.useTimescaleDBHADefaults" .) "true" -}}
    {{- 1000 -}}
  {{- else -}}
    {{- 26 -}}
  {{- end -}}
{{- end -}}


{{/*
Check if a list of objects has a set key value pairs
*/}}
{{- /* Usage: {{ include "helpers.hasKeyValue" (list .Values.list (list (list "key" "value"))) }} */}}
{{- /* Returns the string true if the list has an item matching the key value pairs */}}
{{- define "helpers.hasKeyValue" -}}
  {{- $list := index . 0 }}
  {{- $kvPairs := index . 1 }}

  {{- range $list }}
    {{- $item := . }}
    {{- $valid := true }}
    {{- range $kvPairs }}
      {{- $key := index . 0 -}}
      {{- $value := index . 1 -}}
      {{- if or (not (hasKey $item $key)) (not (eq (get $item $key) $value)) -}}
        {{- $valid = false -}}
        {{- break -}}
      {{- end -}}
    {{- end -}}
    {{- if $valid -}}
      {{- "true" -}}
      {{- break -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{/*
Similar to the omit function, returns a list of items that do not match the key value pairs
*/}}
{{- /* Usage: {{ include "helpers.omitKeyValue" (list .Values.list (list (list "key" "value"))) }} */}}
{{- /* Returns a YAML list without the items matching the key value pairs */}}
{{- define "helpers.omitKeyValue" -}}
  {{- $list := index . 0 }}
  {{- $kvPairs := index . 1 }}
  {{- $newList := list }}

  {{- range $list }}
    {{- $item := . }}
    {{- $shouldOmit := false }}
    {{- range $kvPairs }}
      {{- $key := index . 0 -}}
      {{- $value := index . 1 -}}
      {{- if and (hasKey $item $key) (eq (get $item $key) $value) -}}
        {{- $shouldOmit = true -}}
      {{- end -}}
    {{- end -}}
    {{- if not $shouldOmit -}}
      {{- $newList = append $newList $item -}}
    {{- end -}}
  {{- end -}}
  {{- $newList | toYaml }}
{{ end -}}


{{/*
Given a list of objects, returns the first item that matches the key value pairs specified
*/}}
{{- /* Usage: {{ include "helpers.fetchKeyValue" (list .Values.list (list (list "key" "value"))) }} */}}
{{- /* Returns a YAML object of the first item in the list has an item matching the key value pairs */}}
{{- define "helpers.fetchKeyValue" -}}
  {{- $list := index . 0 }}
  {{- $kvPairs := index . 1 }}
  {{- range $list }}
    {{- $item := . }}
    {{- $valid := true }}
    {{- range $kvPairs }}
      {{- $key := index . 0 -}}
      {{- $value := index . 1 -}}
      {{- if or (not (hasKey $item $key)) (not (eq (get $item $key) $value)) -}}
        {{- $valid = false -}}
        {{- break -}}
      {{- end -}}
    {{- end -}}
    {{- if $valid -}}
      {{- toYaml $item -}}
      {{- break -}}
    {{- end -}}
  {{- end -}}
{{- end -}}

{{- define "cluster.barmanPluginEnabled" -}}
  {{- eq (include "helpers.hasKeyValue" (list .Values.cluster.plugins (list (list "name" "barman-cloud.cloudnative-pg.io") (list "isWALArchiver" true)))) "true" -}}
{{- end -}}

{{- define "cluster.barmanPluginRequired" -}}
  {{- $required := false -}}
  {{- if and .Values.backups.enabled (eq .Values.backups.method "plugin") -}}
    {{- if eq .Values.backups.pluginConfiguration.name "barman-cloud.cloudnative-pg.io" -}}
      {{- $required = true -}}
    {{- end -}}
  {{- end -}}
  {{- $required -}}
{{- end -}}

{{/*
Name of the ObjectStore used by the barman-cloud.cloudnative-pg.io plugin.
Returns the plugin's `barmanObjectName` parameter when set, otherwise defaults to "<fullname>-<suffix>".
Expects a dict with:
  - context: the root scope
  - suffix: "backups" (reads parameters from the cluster.plugins entry) or "recovery" (reads recovery.pluginConfiguration.parameters)
*/}}
{{- define "cluster.barmanObjectName" -}}
  {{- $parameters := dict -}}
  {{- if eq .suffix "recovery" -}}
    {{- $parameters = coalesce .context.Values.recovery.pluginConfiguration.parameters dict -}}
  {{- else -}}
    {{- $barmanPlugin := include "helpers.fetchKeyValue" (list .context.Values.cluster.plugins (list (list "name" "barman-cloud.cloudnative-pg.io"))) | fromYaml -}}
    {{- $parameters = coalesce $barmanPlugin.parameters dict -}}
  {{- end -}}
  {{- $parameters.barmanObjectName | default (printf "%s-%s" (include "cluster.fullname" .context) .suffix) -}}
{{- end -}}
