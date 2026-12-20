{{- define "agentops-shadow.obj.admission" -}}
{{- if and .Values.shadow.enabled .Values.shadow.admission.enabled }}
{{- if semverCompare "<1.30.0-0" .Capabilities.KubeVersion.Version }}{{ fail "shadow.admission.enabled needs Kubernetes 1.30 or later (ValidatingAdmissionPolicy GA); on 1.29 set shadow.admission.enabled=false and enforce the same rules another way" }}{{ end }}
{{- /* lookup answers empty under helm template and --dry-run, so this guards a real install or upgrade only. */ -}}
{{- $held := lookup "admissionregistration.k8s.io/v1" "ValidatingAdmissionPolicy" "" "agentops-shadow-pod-hardening" }}
{{- if $held }}
{{- $note := $held.metadata.annotations | default dict }}
{{- $owner := get $note "meta.helm.sh/release-name" }}
{{- $ownerNs := get $note "meta.helm.sh/release-namespace" }}
{{- if or (ne $owner .Release.Name) (ne $ownerNs .Release.Namespace) }}{{ fail (printf "ValidatingAdmissionPolicy agentops-shadow-pod-hardening is cluster-wide with a fixed name, and %s. A cluster runs one shadow release: add this namespace to that release's namespaces (helm upgrade --reuse-values), or set shadow.admission.enabled=false here when that release already covers it." (ternary (printf "release %s in namespace %s owns it" $owner $ownerNs) "no Helm release owns it" (ne $owner "")))  }}{{ end }}
{{- end }}
{{- $key := .Values.shadow.podLabel.key }}
{{- $val := .Values.shadow.podLabel.value }}
{{- $image := .Values.shadow.probe.image }}
{{- $reject := .Values.shadow.reject.enabled }}
{{- $rejectImage := .Values.shadow.reject.image }}
{{- if and $reject (not $rejectImage) }}{{ fail "shadow.reject.image is required when shadow.reject.enabled: admission pins it, and there is no default" }}{{ end }}
{{- if and $reject (not (regexMatch `^[^@:/\s]+(:[0-9]+)?(/[^@:/\s]+)+@sha256:[0-9a-f]{64}$` $rejectImage)) }}{{ fail "shadow.reject.image must be repo@sha256:<64 hex> (no tag): koperator pins every init image to a digest, and admission compares the string" }}{{ end }}
{{- $rejectMounts := include "agentops-shadow.mountsAre" (dict "c" "c" "entries" (list (dict "name" "probe-code" "path" "/probe" "ro" true) (dict "name" "shadow-reject-tmp" "path" "/tmp" "ro" false))) }}
{{- $rejectPinned := printf "c.name == 'shadow-network-reject' && c.image == '%s' && has(c.command) && c.command == ['sh', '/probe/reject.sh'] && !has(c.restartPolicy) && has(c.securityContext) && has(c.securityContext.allowPrivilegeEscalation) && c.securityContext.allowPrivilegeEscalation == false && has(c.securityContext.capabilities) && has(c.securityContext.capabilities.add) && c.securityContext.capabilities.add == ['NET_ADMIN'] && has(c.securityContext.runAsUser) && c.securityContext.runAsUser == 0 && has(c.securityContext.readOnlyRootFilesystem) && c.securityContext.readOnlyRootFilesystem == true && has(c.env) && dyn(c.env) == [{'name': 'XTABLES_LOCKFILE', 'value': '/tmp/xtables.lock'}] && (!has(c.args) || size(c.args) == 0) && (!has(c.workingDir) || c.workingDir == '') && %s && !has(c.lifecycle) && !has(c.livenessProbe) && !has(c.readinessProbe) && !has(c.startupProbe)" $rejectImage $rejectMounts }}
{{- $rejectName := "" }}
{{- if $reject }}{{ $rejectName = "'shadow-network-reject', " }}{{ end }}
{{- $orPinned := "" }}
{{- if $reject }}{{ $orPinned = printf " || (%s)" $rejectPinned }}{{ end }}
{{- $preload := .Values.shadow.proxy.preloadImage }}
{{- $caSecret := .Values.shadow.podCaSecret }}
{{- $probeMounts := list
  (dict "name" "probe-code" "path" "/probe" "ro" true)
  (dict "name" "probe-config" "path" "/etc/shadow-probe" "ro" true)
  (dict "name" "shadow-ca" "path" "/etc/shadow-ca" "ro" true)
  (dict "name" "shadow-proof" "path" "/proof" "ro" false)
  (dict "name" "shadow-kube-token" "path" "/var/run/secrets/kubernetes.io/serviceaccount" "ro" true) }}
{{- $preloadMounts := list (dict "name" "node-preload" "path" "/preload" "ro" false) }}
{{- $caMounts := list (dict "name" "ca-certs" "path" "/etc/agentops/ca" "ro" true) (dict "name" "ca-bundle" "path" "/etc/agentops/ca-bundle" "ro" false) }}
{{- $workerMounts := list
  (dict "name" "agent-config" "path" "/etc/agentops/agent" "ro" true)
  (dict "name" "agent-skills" "path" "/etc/agentops/agent/skills" "ro" true)
  (dict "name" "agent-agents" "path" "/etc/agentops/agent/.claude/agents" "ro" true)
  (dict "name" "tmp" "path" "/tmp" "ro" false)
  (dict "name" "home" "path" "/home/agentops" "ro" false)
  (dict "name" "shadow-proof" "path" "/proof" "ro" true)
  (dict "name" "shadow-ca" "path" "/etc/shadow-ca" "ro" true)
  (dict "name" "node-preload" "path" "/node-preload" "ro" true)
  (dict "name" "ca-certs" "path" "/etc/ssl/certs/ca-certificates.crt" "ro" true "sub" "ca-certificates.crt")
  (dict "name" "ca-bundle" "path" "/etc/ssl/certs/ca-certificates.crt" "ro" true "sub" "ca-certificates.crt") }}
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicy
metadata:
  name: agentops-shadow-pod-hardening
  labels:
    {{- include "agentops-shadow.labels" . | nindent 4 }}
spec:
  failurePolicy: Fail
  matchConstraints:
    resourceRules:
      - apiGroups: [""]
        apiVersions: ["v1"]
        operations: ["CREATE", "UPDATE"]
        resources: ["pods", "pods/ephemeralcontainers"]
  {{- /* In place of a binding objectSelector, which cannot match one of two label keys. */}}
  matchConditions:
    - name: shadow-labelled
      expression: >-
        {{ include "agentops-shadow.labelled" (dict "obj" "object" "key" $key "val" $val) }} ||
        (request.operation == 'UPDATE' && {{ include "agentops-shadow.labelled" (dict "obj" "oldObject" "key" $key "val" $val) }})
  variables:
    - name: isShadow
      expression: >-
        {{ include "agentops-shadow.labelled" (dict "obj" "object" "key" $key "val" $val) }}
    - name: wasShadow
      expression: >-
        request.operation == 'UPDATE' && {{ include "agentops-shadow.labelled" (dict "obj" "oldObject" "key" $key "val" $val) }}
    - name: enforced
      expression: >-
        variables.isShadow && !(variables.wasShadow && object.spec == oldObject.spec)
    - name: inits
      expression: "has(object.spec.initContainers) ? object.spec.initContainers : []"
    - name: workers
      expression: "(has(object.spec.containers) ? object.spec.containers : []).filter(c, c.name == 'worker')"
    - name: wmounts
      expression: "size(variables.workers) == 1 && has(variables.workers[0].volumeMounts) ? variables.workers[0].volumeMounts : []"
    - name: preloadPresent
      expression: "variables.inits.exists(c, c.name == 'shadow-node-preload')"
    - name: caInit
      expression: "variables.inits.exists(c, c.name == 'ca-bundle')"
    - name: sharedVolumes
      expression: >-
        (has(object.spec.volumes) ? object.spec.volumes : []).filter(v,
        !(has(v.emptyDir) || has(v.configMap) || has(v.secret) || has(v.projected) || has(v.downwardAPI))).map(v, v.name)
  validations:
    - expression: "!variables.enforced || !has(object.spec.hostNetwork) || object.spec.hostNetwork == false"
      message: "shadow pods must not use hostNetwork"
    - expression: >-
        !variables.enforced || ((!has(object.spec.hostPID) || object.spec.hostPID == false) &&
        (!has(object.spec.hostIPC) || object.spec.hostIPC == false))
      message: "shadow pods must not use hostPID or hostIPC"
    - expression: "!variables.enforced || !has(object.spec.shareProcessNamespace) || object.spec.shareProcessNamespace == false"
      message: "shadow pods must not share the process namespace: a sidecar could write through /proc into the preload copy"
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) ? object.spec.volumes : []).all(v, !has(v.hostPath))
      message: "shadow pods must not mount a hostPath volume"
    - expression: >-
        !variables.enforced || (has(object.spec.initContainers) ? object.spec.initContainers : []).all(c,
        !has(c.restartPolicy) || c.restartPolicy != 'Always' || c.name == 'shadow-network-watch')
      message: "the only sidecar init container a shadow pod may have is shadow-network-watch"
    - expression: "!variables.wasShadow || variables.isShadow"
      message: "the shadow label cannot be removed from a running shadow pod"
    - expression: >-
        !variables.isShadow || (has(object.metadata.labels) && {{ $key | toJson }} in object.metadata.labels &&
        object.metadata.labels[{{ $key | toJson }}] == {{ $val | toJson }})
      message: "a shadow pod must carry the label {{ $key }}, which the shadow network policies select"
    {{- /* The allowlist: a labeled shadow pod is its chart's pod and nothing else. Identity clauses join the next block. */}}
    - expression: >-
        !variables.enforced || variables.inits.map(c, c.name) == [{{ $rejectName }}'shadow-network-proof', 'shadow-network-watch']
        || variables.inits.map(c, c.name) == [{{ $rejectName }}'shadow-network-proof', 'shadow-network-watch', 'ca-bundle']
        {{- if $preload }}
        || variables.inits.map(c, c.name) == [{{ $rejectName }}'shadow-network-proof', 'shadow-network-watch', 'shadow-node-preload']
        || variables.inits.map(c, c.name) == [{{ $rejectName }}'shadow-network-proof', 'shadow-network-watch', 'shadow-node-preload', 'ca-bundle']
        {{- end }}
      message: "shadow pods may not add init containers: they run exactly {{ if $reject }}shadow-network-reject, {{ end }}shadow-network-proof, shadow-network-watch, then shadow-node-preload (only when a proxy image is configured, pinned), then the chart's own ca-bundle when a CA bundle is set"
    - expression: >-
        !variables.enforced || variables.inits.all(c, c.name == 'shadow-network-watch' ? (has(c.restartPolicy) && c.restartPolicy == 'Always') : !has(c.restartPolicy))
      message: "shadow pods may not add sidecar init containers: only shadow-network-watch has restartPolicy Always"
    - expression: >-
        !variables.enforced || variables.inits.all(c, !(c.name in ['shadow-network-proof', 'shadow-network-watch']) ||
        ((!has(c.args) || size(c.args) == 0) && (!has(c.envFrom) || size(c.envFrom) == 0) &&
        (!has(c.workingDir) || c.workingDir == '') && !has(c.lifecycle) && !has(c.startupProbe) &&
        (!has(c.stdin) || c.stdin == false) && (!has(c.stdinOnce) || c.stdinOnce == false) && (!has(c.tty) || c.tty == false) &&
        has(c.env) && size(c.env) == 5 &&
        c.env[0].name == 'SHADOW_AGENT_ID' && has(c.env[0].value) && !has(c.env[0].valueFrom) &&
        c.env[1].name == 'SHADOW_DEPLOY_KIND' && has(c.env[1].value) && c.env[1].value in ['hosted', 'self_hosted', 'observe_only', 'koperator'] && !has(c.env[1].valueFrom) &&
        c.env[2].name == 'POD_NAME' && !has(c.env[2].value) && has(c.env[2].valueFrom) && has(c.env[2].valueFrom.fieldRef) &&
        c.env[2].valueFrom.fieldRef.fieldPath == 'metadata.name' && !has(c.env[2].valueFrom.secretKeyRef) &&
        c.env[3].name == 'POD_UID' && !has(c.env[3].value) && has(c.env[3].valueFrom) && has(c.env[3].valueFrom.fieldRef) &&
        c.env[3].valueFrom.fieldRef.fieldPath == 'metadata.uid' && !has(c.env[3].valueFrom.secretKeyRef) &&
        c.env[4].name == 'SHADOW_REPORT_TOKEN' && !has(c.env[4].value) && has(c.env[4].valueFrom) && has(c.env[4].valueFrom.secretKeyRef) &&
        !has(c.env[4].valueFrom.fieldRef) && has(c.env[4].valueFrom.secretKeyRef.name) && has(c.env[4].valueFrom.secretKeyRef.key) &&
        (!has(c.env[4].valueFrom.secretKeyRef.optional) || c.env[4].valueFrom.secretKeyRef.optional == false) &&
        variables.workers.exists(w, has(w.env) && w.env.exists(e, e.name == 'AGENTOPS_WORKER_TOKEN' && has(e.valueFrom) && has(e.valueFrom.secretKeyRef) &&
        e.valueFrom.secretKeyRef.name == c.env[4].valueFrom.secretKeyRef.name && e.valueFrom.secretKeyRef.key == c.env[4].valueFrom.secretKeyRef.key))))
      message: "the probe init containers of a shadow pod must run as the chart renders them: no args, envFrom, workingDir, lifecycle, startupProbe, stdin or tty, and the chart's five env entries with their value sources (the report token is the worker's own AGENTOPS_WORKER_TOKEN secret)"
    - expression: >-
        !variables.enforced || variables.inits.all(c, !(c.name in ['shadow-network-proof', 'shadow-network-watch']) ||
        {{ include "agentops-shadow.mountsAre" (dict "c" "c" "entries" $probeMounts) }})
      message: "the probe init containers of a shadow pod must mount exactly the chart's volumes, each at its own path, as the chart sets it"
    - expression: >-
        !variables.enforced || variables.inits.all(c, !(c.name in ['shadow-network-proof', 'shadow-network-watch']) ||
        (c.name == 'shadow-network-proof' ? (!has(c.readinessProbe) && !has(c.livenessProbe)) :
        (has(c.readinessProbe) && has(c.readinessProbe.exec) && c.readinessProbe.exec.command == ['python', '/probe/probe', '--mode', 'ready'] &&
        has(c.livenessProbe) && has(c.livenessProbe.exec) && c.livenessProbe.exec.command == ['python', '/probe/probe', '--mode', 'live'])))
      message: "the probe init containers of a shadow pod must keep the chart's readiness and liveness probes, and the proof container has none"
    - expression: >-
        !variables.enforced || (has(object.spec.containers) ? object.spec.containers : []).map(c, c.name) == ['worker']
      message: "shadow pods may not add containers: the worker is the only container"
    - expression: "!variables.enforced || !has(object.spec.ephemeralContainers) || size(object.spec.ephemeralContainers) == 0"
      message: "shadow pods may not add ephemeral containers"
    - expression: >-
        !variables.enforced || (has(object.spec.initContainers) && object.spec.initContainers.exists(c,
        c.name == 'shadow-network-proof' && c.image == {{ $image | toJson }} && has(c.command) &&
        c.command == ['python', '/probe/probe', '--mode', 'init']))
      message: "a shadow pod must carry the shadow-network-proof init container, unchanged"
    - expression: >-
        !variables.enforced || (has(object.spec.initContainers) && object.spec.initContainers.exists(c,
        c.name == 'shadow-network-watch' && c.image == {{ $image | toJson }} && has(c.restartPolicy) && c.restartPolicy == 'Always' &&
        has(c.command) && c.command == ['python', '/probe/probe', '--mode', 'watch']))
      message: "a shadow pod must carry the shadow-network-watch sidecar, unchanged"
    - expression: >-
        !variables.enforced || (has(object.spec.initContainers) ? object.spec.initContainers : []).all(c,
        c.name != 'shadow-node-preload' || {{ if $preload }}(c.image == {{ $preload | toJson }} &&
        has(c.command) && c.command == ['cp', '-R', '/node-preload/.', '/preload/'] &&
        (!has(c.args) || size(c.args) == 0) && !has(c.restartPolicy) &&
        (!has(c.env) || size(c.env) == 0) && (!has(c.envFrom) || size(c.envFrom) == 0) &&
        (!has(c.workingDir) || c.workingDir == '') && !has(c.lifecycle) &&
        !has(c.livenessProbe) && !has(c.readinessProbe) && !has(c.startupProbe) &&
        (!has(c.stdin) || c.stdin == false) && (!has(c.stdinOnce) || c.stdinOnce == false) && (!has(c.tty) || c.tty == false) &&
        has(c.volumeMounts) && size(c.volumeMounts) == 1 && c.volumeMounts.all(m,
        m.name == 'node-preload' && m.mountPath == '/preload' &&
        (!has(m.readOnly) || m.readOnly == false) && (!has(m.subPath) || m.subPath == '') &&
        (!has(m.subPathExpr) || m.subPathExpr == '') && !has(m.mountPropagation) && !has(m.recursiveReadOnly))){{ else }}false{{ end }})
      message: "a shadow pod's shadow-node-preload init container must run the configured shadow.proxy.preloadImage with the chart's copy command and nothing else: no args, restartPolicy, env, envFrom, workingDir, lifecycle, probes, stdin or tty, and exactly the writable node-preload mount at /preload; none is allowed when the image is empty"
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) ? object.spec.volumes : []).exists(v, v.name == 'node-preload') == variables.preloadPresent
      message: "a shadow pod has the node-preload volume exactly when it has the shadow-node-preload init container"
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) ? object.spec.volumes : []).all(v,
        v.name != 'node-preload' || has(v.emptyDir))
      message: "the node-preload volume of a shadow pod must be an emptyDir"
    - expression: >-
        !variables.enforced || !(variables.inits.exists(c, has(c.volumeMounts) && c.volumeMounts.exists(m, m.name == 'node-preload')) ||
        (has(object.spec.containers) ? object.spec.containers : []).exists(c, has(c.volumeMounts) && c.volumeMounts.exists(m, m.name == 'node-preload'))) ||
        (has(object.spec.volumes) && object.spec.volumes.exists(v, v.name == 'node-preload' && has(v.emptyDir)))
      message: "a container that mounts node-preload needs the node-preload emptyDir volume in the same shadow pod"
    - expression: >-
        !variables.enforced || (has(object.spec.initContainers) ? object.spec.initContainers : []).all(c,
        c.name == 'shadow-node-preload' || !has(c.volumeMounts) || !c.volumeMounts.exists(m, m.name == 'node-preload'))
      message: "only the shadow-node-preload init container may mount the node-preload volume of a shadow pod"
    - expression: >-
        !variables.enforced || (has(object.spec.containers) ? object.spec.containers : []).all(c,
        !has(c.volumeMounts) || c.volumeMounts.all(m, m.name != 'node-preload' ||
        (c.name == 'worker' && has(m.readOnly) && m.readOnly == true && m.mountPath == '/node-preload' &&
        (!has(m.subPath) || m.subPath == '') && (!has(m.subPathExpr) || m.subPathExpr == ''))))
      message: "only the worker container may mount the node-preload volume of a shadow pod, read-only, at /node-preload and without a subPath"
    - expression: >-
        !variables.enforced || (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : []).all(c,
        !has(c.volumeMounts) || !c.volumeMounts.exists(m, m.name == 'node-preload'))
      message: "an ephemeral container of a shadow pod must not mount the node-preload volume"
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) && object.spec.volumes.exists(v,
        v.name == 'probe-code' && has(v.configMap) && v.configMap.name == 'agentops-shadow-probe'))
      message: "a shadow pod must mount the probe code from the agentops-shadow-probe ConfigMap"
{{- if $reject }}
    - expression: >-
        !variables.enforced || (has(object.spec.containers) ? object.spec.containers : []).all(c, c.name != 'shadow-network-reject')
      message: "a shadow pod may carry shadow-network-reject only as the init container"
    - expression: >-
        !variables.isShadow || (has(object.spec.initContainers) && object.spec.initContainers.exists(c, {{ $rejectPinned }}))
      message: "a shadow pod must carry the shadow-network-reject init container, unchanged"
{{- end }}
    - expression: >-
        !variables.enforced || variables.inits.all(c, c.name != 'shadow-node-preload' ||
        {{ include "agentops-shadow.mountsAre" (dict "c" "c" "entries" $preloadMounts) }})
      message: "the shadow-node-preload init container must mount exactly the node-preload volume at /preload, as the chart sets it"
    - expression: >-
        !variables.enforced || variables.inits.all(c, c.name != 'ca-bundle' ||
        (c.image == object.spec.containers[0].image && has(c.command) &&
        c.command == ['/bin/sh', '-c', 'awk 1 /etc/ssl/certs/ca-certificates.crt /etc/agentops/ca/* > /etc/agentops/ca-bundle/ca-certificates.crt'] &&
        (!has(c.args) || size(c.args) == 0) && (!has(c.env) || size(c.env) == 0) && (!has(c.envFrom) || size(c.envFrom) == 0) &&
        (!has(c.workingDir) || c.workingDir == '') && !has(c.lifecycle) && !has(c.livenessProbe) && !has(c.readinessProbe) && !has(c.startupProbe) &&
        (!has(c.stdin) || c.stdin == false) && (!has(c.stdinOnce) || c.stdinOnce == false) && (!has(c.tty) || c.tty == false) &&
        {{ include "agentops-shadow.mountsAre" (dict "c" "c" "entries" $caMounts) }}))
      message: "the ca-bundle init container of a shadow pod must run the worker's image with the chart's command and exactly its two mounts"
    - expression: >-
        !variables.enforced || (variables.wmounts.all(m, {{ range $i, $e := $workerMounts }}{{ if $i }} || {{ end }}{{ include "agentops-shadow.mountIs" (dict "m" "m" "name" $e.name "path" $e.path "ro" $e.ro "sub" $e.sub) }}{{ end }}) &&
        {{- range $n := list "agent-config" "tmp" "home" "shadow-proof" "shadow-ca" }}
        size(variables.wmounts.filter(m, m.name == {{ $n | toJson }})) == 1 &&
        {{- end }}
        {{- range $n := list "agent-skills" "agent-agents" "ca-certs" }}
        size(variables.wmounts.filter(m, m.name == {{ $n | toJson }})) <= 1 &&
        {{- end }}
        size(variables.wmounts.filter(m, m.name == 'node-preload')) == (variables.preloadPresent ? 1 : 0) &&
        size(variables.wmounts.filter(m, m.name == 'ca-bundle')) == (variables.caInit ? 1 : 0) &&
        (!variables.caInit || size(variables.wmounts.filter(m, m.name == 'ca-certs')) == 0))
      message: "the worker of a shadow pod must mount exactly the chart's set, each entry once: the fixed mounts, the optional skills, agents and CA mounts the chart renders, and node-preload exactly when shadow-node-preload is present"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : [])).all(c,
        has(c.securityContext) && dyn(c.securityContext).all(k, k in ['allowPrivilegeEscalation', 'readOnlyRootFilesystem', 'runAsNonRoot', 'runAsUser',
        'capabilities', 'seccompProfile']) &&
        (!has(c.securityContext.capabilities) || dyn(c.securityContext.capabilities).all(k, k == 'drop' ||
        (k == 'add' && {{ if $reject }}(size(c.securityContext.capabilities.add) == 0{{ $orPinned }}){{ else }}size(c.securityContext.capabilities.add) == 0{{ end }}))) &&
        (!has(c.securityContext.seccompProfile) || dyn(c.securityContext.seccompProfile).all(k, k == 'type')))
      message: "shadow pod containers may set only the securityContext keys the chart renders (allowPrivilegeEscalation, readOnlyRootFilesystem, runAsNonRoot, runAsUser, capabilities.drop, seccompProfile.type): no runAsGroup, privileged, procMount or any other key"
    - expression: >-
        !variables.enforced || ((variables.inits + (has(object.spec.containers) ? object.spec.containers : []) +
        (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : [])).all(c, !has(c.volumeMounts) ||
        c.volumeMounts.all(m, m.mountPath.startsWith('/') && !m.mountPath.contains('//') && !m.mountPath.contains('/./') &&
        !m.mountPath.contains('/../') && !m.mountPath.endsWith('/.') && !m.mountPath.endsWith('/..'))))
      message: "shadow pod mount paths must be canonical: absolute, with no //, /./, /../ or a trailing /. or /.."
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) ? object.spec.volumes : []).all(v,
        (v.name in ['agent-config', 'agent-skills', 'agent-agents', 'ca-certs'] && dyn(v).all(k, k in ['name', 'configMap']) && has(v.configMap)) ||
        (v.name in ['tmp', 'home', 'shadow-proof', 'node-preload', 'ca-bundle'{{ if $reject }}, 'shadow-reject-tmp'{{ end }}] && dyn(v).all(k, k in ['name', 'emptyDir']) && has(v.emptyDir)) ||
        (v.name == 'probe-code' && dyn(v).all(k, k in ['name', 'configMap']) && has(v.configMap) && v.configMap.name == 'agentops-shadow-probe' &&
        has(v.configMap.items) && dyn(v.configMap.items) == [{'key': 'probe', 'path': 'probe'}{{ if $reject }}, {'key': 'reject.sh', 'path': 'reject.sh'}{{ end }}] && (!has(v.configMap.optional) || v.configMap.optional == false)) ||
        (v.name == 'probe-config' && dyn(v).all(k, k in ['name', 'configMap']) && has(v.configMap) && v.configMap.name == 'agentops-shadow-probe' &&
        has(v.configMap.items) && dyn(v.configMap.items) == [{'key': 'config.json', 'path': 'config.json'}] && (!has(v.configMap.optional) || v.configMap.optional == false)) ||
        (v.name == 'shadow-ca' && dyn(v).all(k, k in ['name', 'secret']) && has(v.secret) && v.secret.secretName == {{ $caSecret | toJson }} &&
        has(v.secret.items) && dyn(v.secret.items) == [{'key': 'ca.crt', 'path': 'ca.crt'}] && (!has(v.secret.optional) || v.secret.optional == false)) ||
        (v.name == 'shadow-kube-token' && dyn(v).all(k, k in ['name', 'projected']) && has(v.projected)))
      message: "shadow pods may use only the chart's own volumes, each by its name and type: no csi, image, ephemeral, pvc, nfs or unknown volume"
    {{- /* Identity: the pod runs as the shared read-only account, the worker holds no kube token, and only the probes mount the projected one. */}}
    - expression: >-
        !variables.enforced || (has(object.spec.serviceAccountName) && object.spec.serviceAccountName == {{ .Values.shadow.serviceAccounts.shadow | toJson }} &&
        (!has(object.spec.serviceAccount) || object.spec.serviceAccount == {{ .Values.shadow.serviceAccounts.shadow | toJson }}))
      message: {{ printf "a shadow pod must run as the %s service account, the one read-only identity every shadow copy shares: no other serviceAccountName" .Values.shadow.serviceAccounts.shadow | toJson }}
    - expression: >-
        !variables.enforced || (has(object.spec.automountServiceAccountToken) && object.spec.automountServiceAccountToken == false)
      message: "a shadow pod must set automountServiceAccountToken false: the worker gets no kube token, and the probes mount their own"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : []) +
        (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : [])).all(c,
        c.name in ['shadow-network-proof', 'shadow-network-watch'] || !has(c.volumeMounts) ||
        c.volumeMounts.all(m, m.name != 'shadow-kube-token' && !m.mountPath.contains('kubernetes.io/serviceaccount')))
      message: "only the shadow-network-proof and shadow-network-watch containers of a shadow pod may mount the shadow-kube-token volume or anything at a kubernetes.io/serviceaccount path: the worker and every other container hold no kube token"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : []) +
        (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : [])).all(c, !has(c.volumeMounts) ||
        c.volumeMounts.all(m, m.name != 'shadow-kube-token' || (has(m.readOnly) && m.readOnly == true &&
        m.mountPath == '/var/run/secrets/kubernetes.io/serviceaccount' && (!has(m.subPath) || m.subPath == '') && (!has(m.subPathExpr) || m.subPathExpr == ''))))
      message: "the shadow-kube-token volume of a shadow pod must be mounted read-only at /var/run/secrets/kubernetes.io/serviceaccount, without a subPath"
    - expression: >-
        !variables.enforced || (has(object.spec.volumes) ? object.spec.volumes : []).all(v,
        v.name != 'shadow-kube-token' || (has(v.projected) && dyn(v.projected).all(k, k in ['sources', 'defaultMode']) && has(v.projected.sources) &&
        size(v.projected.sources) == 2 &&
        dyn(v.projected.sources[0]).all(k, k == 'serviceAccountToken') && has(v.projected.sources[0].serviceAccountToken) &&
        dyn(v.projected.sources[0].serviceAccountToken).all(k, k in ['path', 'expirationSeconds']) &&
        v.projected.sources[0].serviceAccountToken.path == 'token' &&
        (!has(v.projected.sources[0].serviceAccountToken.expirationSeconds) || v.projected.sources[0].serviceAccountToken.expirationSeconds == 3600) &&
        dyn(v.projected.sources[1]).all(k, k == 'configMap') && has(v.projected.sources[1].configMap) &&
        dyn(v.projected.sources[1].configMap).all(k, k in ['name', 'items']) && v.projected.sources[1].configMap.name == 'kube-root-ca.crt' &&
        has(v.projected.sources[1].configMap.items) && dyn(v.projected.sources[1].configMap.items) == [{'key': 'ca.crt', 'path': 'ca.crt'}]))
      message: "the shadow-kube-token volume of a shadow pod must project exactly the pod's own service account token (path token, no custom audience) and the kube-root-ca.crt CA, nothing else"
    {{- /* Env: no envFrom, and the worker's only secret env are its own two credentials. A per-release secret name cannot be pinned; the report token's tie to the worker token is above. */}}
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : []) +
        (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : [])).all(c, !has(c.envFrom) || size(c.envFrom) == 0)
      message: "shadow pod containers may not use envFrom: a Secret or ConfigMap bulk-loaded into the environment could carry a kube or cloud credential past the worker's no-token rule"
    - expression: >-
        !variables.enforced || variables.workers.all(c, !has(c.env) || c.env.all(e, !has(e.valueFrom) || !has(e.valueFrom.secretKeyRef) ||
        e.name in ['AGENTOPS_WORKER_TOKEN', 'ANTHROPIC_API_KEY']) &&
        c.env.filter(e, e.name in ['AGENTOPS_WORKER_TOKEN', 'ANTHROPIC_API_KEY']).all(e, size(c.env.filter(x, x.name == e.name)) == 1))
      message: "the worker of a shadow pod may read a Secret into the environment only as AGENTOPS_WORKER_TOKEN or ANTHROPIC_API_KEY, each once: no other secretKeyRef env"
    - expression: >-
        !variables.enforced || variables.workers.all(c, !has(c.env) || c.env.all(e, !has(e.valueFrom) ||
        (dyn(e.valueFrom).all(k, k in ['secretKeyRef', 'fieldRef']) &&
        (has(e.valueFrom.secretKeyRef) ? (!has(e.valueFrom.secretKeyRef.optional) || e.valueFrom.secretKeyRef.optional == false) :
        (has(e.valueFrom.fieldRef) && e.valueFrom.fieldRef.fieldPath in ['metadata.name', 'metadata.uid', 'metadata.namespace'])))))
      message: "the worker of a shadow pod may take an env value only from a required secretKeyRef (never optional) or from a fieldRef to metadata.name, metadata.uid or metadata.namespace: no configMapKeyRef, resourceFieldRef or other field"
    - expression: >-
        !variables.enforced || variables.inits.all(c, !has(c.env) || c.env.all(e, !has(e.valueFrom) || !has(e.valueFrom.secretKeyRef) ||
        (c.name in ['shadow-network-proof', 'shadow-network-watch'] && e.name == 'SHADOW_REPORT_TOKEN')))
      message: "an init container of a shadow pod may read a Secret only as the probe's SHADOW_REPORT_TOKEN"
    - expression: >-
        !variables.enforced || (!has(object.spec.hostAliases) && !has(object.spec.dnsConfig) && !has(object.spec.runtimeClassName) &&
        !has(object.spec.hostUsers) && !has(object.spec.resourceClaims) && !has(object.spec.schedulingGates) && !has(dyn(object.spec).overhead) &&
        !has(object.spec.os) && (request.operation == 'UPDATE' || !has(object.spec.nodeName)) && (!has(object.spec.dnsPolicy) || object.spec.dnsPolicy == 'ClusterFirst') &&
        (!has(object.spec.securityContext) || !has(object.spec.securityContext.sysctls)))
      message: "shadow pods may not set hostAliases, dnsConfig, a non-default dnsPolicy, runtimeClassName, hostUsers, resourceClaims, schedulingGates, overhead, os, nodeName or sysctls"
    - expression: >-
        !variables.enforced || dyn(object.spec).all(k, k in ['containers', 'initContainers', 'volumes', 'enableServiceLinks', 'automountServiceAccountToken',
        'terminationGracePeriodSeconds', 'serviceAccountName', 'securityContext', 'imagePullSecrets', 'nodeSelector', 'affinity', 'tolerations',
        'restartPolicy', 'dnsPolicy', 'schedulerName', 'serviceAccount', 'priority', 'priorityClassName', 'preemptionPolicy'] ||
        (k == 'nodeName' && request.operation == 'UPDATE'))
      message: "shadow pods may set only the pod spec keys the chart renders, plus the ones the apiserver defaults or the scheduler binds: any other key is refused, including keys Kubernetes adds later"
    - expression: >-
        !variables.enforced || ((!has(object.spec.restartPolicy) || object.spec.restartPolicy == 'Always') &&
        (!has(object.spec.serviceAccount) || !has(object.spec.serviceAccountName) || object.spec.serviceAccount == object.spec.serviceAccountName))
      message: "a shadow pod must keep restartPolicy Always and a serviceAccount that matches its serviceAccountName"
    - expression: >-
        !variables.enforced || (has(object.spec.securityContext) && has(object.spec.securityContext.seccompProfile) &&
        object.spec.securityContext.seccompProfile.type == 'RuntimeDefault')
      message: "a shadow pod must run with the RuntimeDefault seccomp profile at pod level"
    - expression: >-
        !variables.enforced || (has(object.spec.securityContext) && dyn(object.spec.securityContext).all(k, k in ['runAsNonRoot', 'runAsUser', 'seccompProfile']) &&
        (!has(object.spec.securityContext.runAsUser) || object.spec.securityContext.runAsUser != 0) &&
        (!has(object.spec.securityContext.runAsNonRoot) || object.spec.securityContext.runAsNonRoot == true))
      message: "a shadow pod's securityContext may set only runAsNonRoot true, a non-zero runAsUser and the RuntimeDefault seccomp profile: no appArmorProfile, seLinuxOptions, windowsOptions, supplemental groups or other keys"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : [])).all(c,
        (has(object.spec.securityContext) && has(object.spec.securityContext.runAsNonRoot) && object.spec.securityContext.runAsNonRoot == true) ||
        (has(c.securityContext) && has(c.securityContext.runAsNonRoot) && c.securityContext.runAsNonRoot == true){{ $orPinned }})
      message: "every container of a shadow pod must run as non-root: runAsNonRoot true at pod level or on the container"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : [])).all(c,
        has(c.securityContext) && has(c.securityContext.allowPrivilegeEscalation) && c.securityContext.allowPrivilegeEscalation == false &&
        (!has(c.securityContext.capabilities) || !has(c.securityContext.capabilities.add) || size(c.securityContext.capabilities.add) == 0{{ $orPinned }}) &&
        (!has(c.securityContext.seccompProfile) || c.securityContext.seccompProfile.type == 'RuntimeDefault') &&
        (c.name in ['worker', 'ca-bundle'] || (has(c.securityContext.seccompProfile) && c.securityContext.seccompProfile.type == 'RuntimeDefault')))
      message: "shadow pod containers must set allowPrivilegeEscalation false, add no capabilities and keep the RuntimeDefault seccomp profile"
    - expression: >-
        !variables.enforced || (variables.inits + (has(object.spec.containers) ? object.spec.containers : [])).all(c,
        !has(c.securityContext.seLinuxOptions) && !has(c.securityContext.appArmorProfile) && !has(c.securityContext.windowsOptions) &&
        (!has(c.securityContext.runAsUser) || c.securityContext.runAsUser != 0{{ $orPinned }}) &&
        (!has(c.securityContext.runAsNonRoot) || c.securityContext.runAsNonRoot == true{{ $orPinned }}) &&
        (!(c.name in ['shadow-network-proof', 'shadow-network-watch', 'shadow-node-preload']) ||
        (has(c.securityContext.runAsUser) && c.securityContext.runAsUser == 65532 && has(c.securityContext.runAsNonRoot) &&
        c.securityContext.runAsNonRoot == true && has(c.securityContext.readOnlyRootFilesystem) && c.securityContext.readOnlyRootFilesystem == true)))
      message: "shadow pod containers may not set seLinuxOptions, appArmorProfile or windowsOptions, may not run as root, and the probe and preload containers run as the chart renders them (user 65532, non-root, read-only root)"
    - expression: >-
        !variables.enforced || ((variables.inits + (has(object.spec.containers) ? object.spec.containers : []) +
        (has(object.spec.ephemeralContainers) ? object.spec.ephemeralContainers : [])).all(c,
        !has(c.ports) || c.ports.all(p, !has(p.hostPort) || p.hostPort == 0)))
      message: "shadow pod containers may not publish a hostPort"
    - expression: >-
        request.operation != 'UPDATE' || !variables.enforced || (variables.workers.all(c, has(oldObject.spec.containers) &&
        oldObject.spec.containers.exists(o, o.name == 'worker' && o.image == c.image)) &&
        variables.inits.all(c, c.name != 'ca-bundle' || (has(oldObject.spec.initContainers) &&
        oldObject.spec.initContainers.exists(o, o.name == 'ca-bundle' && o.image == c.image))))
      message: "the worker and ca-bundle images of a shadow pod cannot change on update"
    - expression: >-
        !variables.enforced || (has(object.spec.containers) ? object.spec.containers : []).all(c, c.name != 'worker' ||
        (variables.inits.exists(i, i.name == 'shadow-node-preload') ?
        (has(c.env) && c.env.filter(e, e.name == 'NODE_OPTIONS').map(e, has(e.value) ? e.value : '') == ['--require /node-preload/preload.js']) :
        (!has(c.env) || !c.env.exists(e, e.name == 'NODE_OPTIONS'))))
      message: "the worker of a shadow pod must carry the chart's NODE_OPTIONS (--require /node-preload/preload.js) exactly when the preload init container is present"
{{- range $list := list "containers" "initContainers" "ephemeralContainers" }}
    {{- $set := printf "(has(object.spec.%s) ? object.spec.%s : [])" $list $list }}
    - expression: >-
        !variables.enforced || {{ $set }}.all(c, !has(c.securityContext) || !has(c.securityContext.privileged) || c.securityContext.privileged == false)
      message: "shadow pod {{ $list }} must not be privileged"
    - expression: >-
        !variables.enforced || {{ $set }}.all(c, !has(c.securityContext) || !has(c.securityContext.capabilities) ||
        !has(c.securityContext.capabilities.add) || !c.securityContext.capabilities.add.exists(cap,
        cap.upperAscii() in ['NET_ADMIN', 'CAP_NET_ADMIN', 'NET_RAW', 'CAP_NET_RAW', 'SYS_ADMIN', 'CAP_SYS_ADMIN', 'BPF', 'CAP_BPF', 'ALL', 'CAP_ALL']){{ if and $reject (eq $list "initContainers") }} ||
        ({{ $rejectPinned }}){{ end }})
      message: "shadow pod {{ $list }} must not add NET_ADMIN, NET_RAW, SYS_ADMIN, BPF or ALL{{ if and $reject (eq $list "initContainers") }}, except NET_ADMIN on the pinned shadow-network-reject init container{{ end }}"
    - expression: >-
        !variables.enforced || {{ $set }}.all(c, has(c.securityContext) && has(c.securityContext.capabilities) &&
        has(c.securityContext.capabilities.drop) && c.securityContext.capabilities.drop.exists(cap, cap.upperAscii() in ['ALL', 'CAP_ALL']))
      message: "shadow pod {{ $list }} must drop ALL capabilities"
    - expression: >-
        !variables.enforced || {{ $set }}.all(c, (!has(c.volumeDevices) || size(c.volumeDevices) == 0) &&
        (!has(c.volumeMounts) || c.volumeMounts.all(m,
        ((!(m.name in variables.sharedVolumes)) || (has(m.readOnly) && m.readOnly == true)) &&
        (m.name != 'shadow-proof' || c.name in ['shadow-network-proof', 'shadow-network-watch'] || (has(m.readOnly) && m.readOnly == true)))))
      message: "a shadow pod must mount shared volumes and the proof read-only, and must not use raw block devices"
    - expression: >-
        !variables.enforced || {{ $set }}.all(c, !has(c.volumeMounts) || c.volumeMounts.all(m,
        m.name == 'node-preload' || !(m.mountPath == '/node-preload' || m.mountPath.startsWith('/node-preload/'))))
      message: "shadow pod {{ $list }} must not mount anything over or under /node-preload"
{{- end }}
---
apiVersion: admissionregistration.k8s.io/v1
kind: ValidatingAdmissionPolicyBinding
metadata:
  name: agentops-shadow-pod-hardening
  labels:
    {{- include "agentops-shadow.labels" . | nindent 4 }}
spec:
  policyName: agentops-shadow-pod-hardening
  validationActions: [Deny]
  matchResources:
    namespaceSelector:
      matchExpressions:
        - key: kubernetes.io/metadata.name
          operator: In
          values:
            {{- range (include "agentops-shadow.namespaces" . | fromJsonArray) }}
            - {{ . | quote }}
            {{- end }}
{{- end }}
{{- end }}
