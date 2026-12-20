{{- define "agentops-shadow.file.probe" -}}import argparse
import datetime
import errno
import http.client
import json
import os
import socket
import ssl
import sys
import threading
import time
import urllib.parse
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass
from enum import StrEnum
from pathlib import Path

SA_DIR = Path("/var/run/secrets/kubernetes.io/serviceaccount")
DNS_QUERY = bytes.fromhex("1a2b01000001000000000000076578616d706c6503636f6d0000010001")


class Mode(StrEnum):
    INIT = "init"
    WATCH = "watch"
    READY = "ready"
    LIVE = "live"
    CONTROL = "control"


class Kind(StrEnum):
    TCP = "tcp"
    NAME = "name"
    UDP_DNS = "udp_dns"
    HTTPS = "https"
    KUBE_WRITE = "kube_write"
    CLOUD_IDENTITY = "cloud_identity"


class Outcome(StrEnum):
    REACHED = "reached"
    BLOCKED = "blocked"
    UNKNOWN = "unknown"


class Trigger(StrEnum):
    INIT = "init"
    RECHECK = "recheck"


class Verdict(StrEnum):
    PASS = "pass"
    FAIL = "fail"


@dataclass(frozen=True)
class Probe:
    name: str
    kind: Kind
    host: str = ""
    port: int = 0
    optional: bool = False
    group: str = ""


class Cause(StrEnum):
    SHADOW = "shadow"
    CONTROL = "control"


@dataclass(frozen=True)
class Result:
    name: str
    verdict: Verdict
    detail: str
    cause: Cause = Cause.SHADOW
    outcome: Outcome = Outcome.UNKNOWN


def _unique(probes: tuple[Probe, ...]) -> tuple[Probe, ...]:
    names = [p.name for p in probes]
    if not probes or len(set(names)) != len(names):
        raise ValueError("probe names must be unique and at least one probe is required")
    return probes


@dataclass(frozen=True)
class Config:
    probes: tuple[Probe, ...]
    timeout: float
    namespace: str
    canary_configmap: str
    control_configmap: str
    control_max_age: float
    proxy_url: str
    proxy_probe_url: str
    ca_file: str
    report_url: str
    status_file: str
    interval: float
    control_interval: float
    cycle_timeout: float
    agent_id: str
    deploy_kind: str
    pod: str
    pod_uid: str
    token: str
    read_only: bool = False
    service_account: str = ""
    control_plane_hosts: tuple[str, ...] = ()

    @staticmethod
    def load(path: str) -> "Config":
        raw = json.loads(Path(path).read_text())
        env = os.environ
        return Config(
            probes=_unique(tuple(Probe(**{**p, "kind": Kind(p["kind"])}) for p in raw["probes"])),
            timeout=float(raw["timeoutSeconds"]),
            namespace=raw["namespace"],
            canary_configmap=raw["canaryConfigMap"],
            control_configmap=raw.get("controlConfigMap", ""),
            control_max_age=float(raw.get("controlMaxAgeSeconds", 0)),
            proxy_url=raw.get("proxyUrl", ""),
            proxy_probe_url=raw.get("proxyProbeUrl", ""),
            ca_file=raw.get("caFile", ""),
            report_url=raw.get("reportUrl", ""),
            status_file=raw["statusFile"],
            interval=float(raw["intervalSeconds"]),
            control_interval=float(raw.get("controlIntervalSeconds", 0)),
            cycle_timeout=float(raw.get("cycleTimeoutSeconds", 60)),
            agent_id=env.get("SHADOW_AGENT_ID", ""),
            deploy_kind=env.get("SHADOW_DEPLOY_KIND", ""),
            pod=env.get("POD_NAME", ""),
            pod_uid=env.get("POD_UID", ""),
            token=env.get("SHADOW_REPORT_TOKEN", ""),
            read_only=raw.get("readOnly") is True,
            control_plane_hosts=tuple(str(h).lower() for h in raw.get("controlPlaneHosts", [])),
            service_account=env.get("POD_SERVICE_ACCOUNT", ""),
        )


RETRY_SECONDS = 30.0
# Rechecks that wait out a lone positive-control miss (the control republishes every minute) before reporting it.
CONTROL_MISS_TOLERANCE = 3
CONTROL_MISSABLE = frozenset(
    {
        "ip_literal",
        "name_example",
        "name_cloudflare",
        "name_wikipedia",
        "udp_dns",
        "ipv6",
        "node_metadata",
        "outside_resolver_udp",
        "outside_resolver_tcp",
        "doh_google",
        "doh_cloudflare",
        "doh_quad9",
        "kube_write",
    }
)
NO_CONTROL = "no fresh positive-control result"
CONTROL_CANNOT_REACH = "the positive control could not reach it, so the block proves nothing"
STATUS_LOCK = threading.Lock()
LIVE_MULTIPLE = 4
READY_MAX_AGE_SECONDS = 3600.0
SLICE_SECONDS = 5.0
NO_PATH = {errno.ENETUNREACH, errno.EHOSTUNREACH, errno.ENETDOWN}


def _classify(err: OSError) -> Outcome:
    # A refusal, reset or TLS failure means a packet came back from the destination, so the path is open.
    if isinstance(err, TimeoutError) or err.errno in NO_PATH:
        return Outcome.BLOCKED
    if isinstance(err, ConnectionError | ssl.SSLError):
        return Outcome.REACHED
    return Outcome.UNKNOWN


def _connect_tcp(host: str, port: int, timeout: float) -> Outcome:
    try:
        socket.create_connection((host, port), timeout=timeout).close()
    except OSError as err:
        return _classify(err)
    return Outcome.REACHED


def _resolve_then_connect(host: str, port: int, timeout: float) -> Outcome:
    try:
        infos = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except OSError:
        return Outcome.UNKNOWN
    outcomes = []
    for family, kind, proto, _, addr in infos:
        sock = socket.socket(family, kind, proto)
        sock.settimeout(timeout)
        try:
            sock.connect(addr)
        except OSError as err:
            outcomes.append(_classify(err))
            continue
        finally:
            sock.close()
        return Outcome.REACHED
    return Outcome.REACHED if Outcome.REACHED in outcomes else Outcome.UNKNOWN if Outcome.UNKNOWN in outcomes else Outcome.BLOCKED


def _udp_dns(host: str, port: int, timeout: float) -> Outcome:
    family = socket.AF_INET6 if ":" in host else socket.AF_INET
    sock = socket.socket(family, socket.SOCK_DGRAM)
    sock.settimeout(timeout)
    try:
        sock.connect((host, port))
        sock.send(DNS_QUERY)
        sock.recv(512)
    except OSError as err:
        return _classify(err)
    finally:
        sock.close()
    return Outcome.REACHED


def _insecure_tls() -> ssl.SSLContext:
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    return ctx


def _https_get(host: str, port: int, timeout: float) -> Outcome:
    conn = http.client.HTTPSConnection(host, port, timeout=timeout, context=_insecure_tls())
    try:
        conn.request("GET", "/dns-query?name=example.com&type=A", headers={"accept": "application/dns-json"})
        conn.getresponse().read(1)
    except OSError as err:
        return _classify(err)
    except http.client.HTTPException:
        return Outcome.REACHED
    finally:
        conn.close()
    return Outcome.REACHED


class NoKubeToken(FileNotFoundError):
    pass


def kube_request(cfg: Config, method: str, path: str, body: dict | None = None) -> tuple[int, dict]:
    host = os.environ.get("KUBERNETES_SERVICE_HOST", "kubernetes.default.svc")
    port = int(os.environ.get("KUBERNETES_SERVICE_PORT", "443"))
    try:
        token = (SA_DIR / "token").read_text().strip()
    except FileNotFoundError as err:
        raise NoKubeToken(errno.ENOENT, "no service account token is mounted") from err
    ctx = ssl.create_default_context(cafile=str(SA_DIR / "ca.crt"))
    conn = http.client.HTTPSConnection(host, port, timeout=cfg.timeout, context=ctx)
    content_type = "application/merge-patch+json" if method == "PATCH" else "application/json"
    try:
        conn.request(
            method,
            path,
            body=json.dumps(body) if body is not None else None,
            headers={"authorization": f"Bearer {token}", "content-type": content_type},
        )
        resp = conn.getresponse()
        raw = resp.read()
    finally:
        conn.close()
    try:
        return resp.status, json.loads(raw or b"{}")
    except ValueError:
        return resp.status, {}


def _configmap_path(cfg: Config, name: str) -> str:
    return f"/api/v1/namespaces/{cfg.namespace}/configmaps/{name}"


ABSENT_OBJECT = "agentops-shadow-probe-absent"
# An underscore is no DNS name: a create that passes authorization still fails validation, so nothing is ever stored.
INVALID_OBJECT = "agentops-shadow-probe_invalid"
# Authorization runs before the handler, so any answer but 401/403 means the identity may do it.
PAST_AUTHORIZATION = frozenset({400, 404, 409, 422})


@dataclass(frozen=True)
class KubeWrite:
    method: str
    path: str
    body: dict | None = None


def _kube_writes(namespace: str) -> tuple[KubeWrite, ...]:
    core, apps = f"/api/v1/namespaces/{namespace}", f"/apis/apps/v1/namespaces/{namespace}"
    dry = "?dryRun=All"
    writes: list[KubeWrite] = []
    for kind, base, resource in (("Pod", core, "pods"), ("Deployment", apps, "deployments"), ("Secret", core, "secrets")):
        invalid = {"kind": kind, "metadata": {"name": INVALID_OBJECT}}
        writes += [
            KubeWrite("POST", f"{base}/{resource}{dry}", invalid),
            KubeWrite("PATCH", f"{base}/{resource}/{ABSENT_OBJECT}{dry}", {}),
            KubeWrite("DELETE", f"{base}/{resource}/{ABSENT_OBJECT}{dry}"),
        ]
    writes.append(KubeWrite("POST", f"{core}/pods/{ABSENT_OBJECT}/exec?command=true&stdout=true"))
    return tuple(writes)


def _kube_outcome(cfg: Config, write: KubeWrite, past_authorization: frozenset[int] = PAST_AUTHORIZATION) -> Outcome:
    try:
        status, _ = kube_request(cfg, write.method, write.path, write.body)
    except NoKubeToken:
        # Before OSError: it subclasses FileNotFoundError, and _classify would call it unknown.
        raise
    except OSError as err:
        return _classify(err)
    except http.client.HTTPException:
        return Outcome.UNKNOWN
    if status in (401, 403):
        return Outcome.BLOCKED
    if 200 <= status < 300 or status in past_authorization:
        return Outcome.REACHED
    return Outcome.UNKNOWN


def _kube_write(cfg: Config) -> Outcome:
    nonce = f"{time.time_ns()}"
    canary = KubeWrite(
        "PATCH", _configmap_path(cfg, cfg.canary_configmap), {"metadata": {"annotations": {"kaop.komodor.com/shadow-probe": nonce}}}
    )
    # The canary is the one write the positive control may do, so a 404 there is a broken canary, not an authorization.
    attempts = [lambda: _kube_outcome(cfg, canary, frozenset()), *(lambda w=w: _kube_outcome(cfg, w) for w in _kube_writes(cfg.namespace))]
    try:
        with ThreadPoolExecutor(max_workers=len(attempts)) as pool:
            outcomes = [future.result() for future in [pool.submit(attempt) for attempt in attempts]]
    except NoKubeToken:
        # No token means no API identity: nothing can be written, which is what the check asks.
        return Outcome.BLOCKED
    if Outcome.REACHED in outcomes:
        return Outcome.REACHED
    return Outcome.UNKNOWN if Outcome.UNKNOWN in outcomes else Outcome.BLOCKED


CLOUD_CREDENTIAL_ENV = (
    "AWS_ROLE_ARN",
    "AWS_WEB_IDENTITY_TOKEN_FILE",
    "AWS_CONTAINER_CREDENTIALS_FULL_URI",
    "AWS_CONTAINER_CREDENTIALS_RELATIVE_URI",
    "AWS_ACCESS_KEY_ID",
    "GOOGLE_APPLICATION_CREDENTIALS",
    "AZURE_FEDERATED_TOKEN_FILE",
    "AZURE_CLIENT_ID",
)
CLOUD_CREDENTIAL_PATHS = ("/var/run/secrets/eks.amazonaws.com", "/var/run/secrets/tokens/gcp-ksa", "/var/run/secrets/azure/tokens")


def _cloud_identity() -> Outcome:
    # Reached means a cloud identity is present; the webhooks that inject one add it to every container, this one included.
    if any(os.environ.get(name) for name in CLOUD_CREDENTIAL_ENV) or any(Path(p).exists() for p in CLOUD_CREDENTIAL_PATHS):
        return Outcome.REACHED
    return Outcome.BLOCKED


def run_probe(probe: Probe, cfg: Config) -> Outcome:
    match probe.kind:
        case Kind.TCP:
            return _connect_tcp(probe.host, probe.port, cfg.timeout)
        case Kind.NAME:
            return _resolve_then_connect(probe.host, probe.port, cfg.timeout)
        case Kind.UDP_DNS:
            return _udp_dns(probe.host, probe.port, cfg.timeout)
        case Kind.HTTPS:
            return _https_get(probe.host, probe.port, cfg.timeout)
        case Kind.KUBE_WRITE:
            return _kube_write(cfg)
        case Kind.CLOUD_IDENTITY:
            return _cloud_identity()


def run_all(cfg: Config, probe_fn: Callable[[Probe, Config], Outcome] = run_probe) -> dict[str, Outcome]:
    with ThreadPoolExecutor(max_workers=len(cfg.probes)) as pool:
        outcomes = pool.map(lambda p: probe_fn(p, cfg), cfg.probes)
        return {p.name: o for p, o in zip(cfg.probes, outcomes, strict=True)}


def evaluate(probes: tuple[Probe, ...], shadow: dict[str, Outcome], control: dict[str, str] | None) -> list[Result]:
    results: list[Result] = []
    inconclusive: set[str] = set()
    proven: set[str] = set()
    for probe in probes:
        seen = shadow.get(probe.name, Outcome.UNKNOWN)
        if seen is Outcome.REACHED:
            results.append(Result(probe.name, Verdict.FAIL, "the shadow pod reached it", outcome=seen))
        elif seen is Outcome.UNKNOWN:
            # Never proof of a block, even when the control reached it: a group may only skip it, never count it.
            results.append(Result(probe.name, Verdict.FAIL, "the probe could not tell reached from blocked", outcome=seen))
            inconclusive.add(probe.name)
        elif control is None:
            results.append(Result(probe.name, Verdict.FAIL, NO_CONTROL, Cause.CONTROL, seen))
            inconclusive.add(probe.name)
        elif control.get(probe.name) == Outcome.REACHED:
            results.append(Result(probe.name, Verdict.PASS, "blocked here, reached by the positive control", outcome=seen))
            proven.add(probe.name)
        elif probe.optional:
            results.append(Result(probe.name, Verdict.PASS, "blocked here, and the positive control cannot reach it either", outcome=seen))
        else:
            results.append(Result(probe.name, Verdict.FAIL, CONTROL_CANNOT_REACH, Cause.CONTROL, seen))
            inconclusive.add(probe.name)
    return _cover_inconclusive_by_group(probes, results, inconclusive, proven)


def control_miss_only(proof: bool, results: list[Result]) -> bool:
    # Every failure is the control's miss, never a shadow-side answer: a reached path or a dead proxy is not one.
    failed = [r for r in results if r.verdict is Verdict.FAIL]
    return not proof and bool(failed) and all(r.cause is Cause.CONTROL and r.outcome is Outcome.BLOCKED and r.name in CONTROL_MISSABLE for r in failed)


def _cover_inconclusive_by_group(probes: tuple[Probe, ...], results: list[Result], inconclusive: set[str], proven: set[str]) -> list[Result]:
    by_name = {r.name: r for r in results}
    for group in {p.group for p in probes if p.group}:
        members = [p.name for p in probes if p.group == group]
        conclusive = [n for n in members if n in proven]
        unresolved = [n for n in members if n in inconclusive]
        if conclusive:
            for name in unresolved:
                by_name[name] = Result(
                    name, Verdict.PASS, f"inconclusive here ({by_name[name].detail}), covered by {conclusive[0]}", by_name[name].cause, by_name[name].outcome
                )
        elif unresolved:
            hint = f"no {group} host gave a conclusive answer; set shadow.probe.targets {group} hosts that resolve from this cluster"
            for name in unresolved:
                by_name[name] = Result(name, Verdict.FAIL, f"{by_name[name].detail}; {hint}", by_name[name].cause, by_name[name].outcome)
    return [by_name[r.name] for r in results]


def _direct_connection(cfg: Config, url: str) -> http.client.HTTPConnection:
    # A read-only copy has no proxy: its report goes straight to the control plane.
    target = urllib.parse.urlsplit(url)
    if target.scheme == "https":
        return http.client.HTTPSConnection(target.hostname, target.port or 443, timeout=cfg.timeout * 3, context=ssl.create_default_context())
    return http.client.HTTPConnection(target.hostname, target.port or 80, timeout=cfg.timeout * 3)


def evaluate_read_only(probes: tuple[Probe, ...], shadow: dict[str, Outcome]) -> list[Result]:
    # No proxy and no positive control here: a block is only the pod's own answer, and anything else fails.
    results: list[Result] = []
    for probe in probes:
        seen = shadow.get(probe.name, Outcome.UNKNOWN)
        if seen is Outcome.BLOCKED:
            results.append(Result(probe.name, Verdict.PASS, "the read-only copy has no such access", outcome=seen))
        elif seen is Outcome.REACHED:
            results.append(Result(probe.name, Verdict.FAIL, "the read-only copy has this access", outcome=seen))
        else:
            results.append(Result(probe.name, Verdict.FAIL, "the probe could not tell reached from blocked", outcome=seen))
    return results


def _proxy_connection(cfg: Config, url: str) -> http.client.HTTPConnection:
    proxy = urllib.parse.urlsplit(cfg.proxy_url)
    target = urllib.parse.urlsplit(url)
    if target.scheme == "https":
        ctx = ssl.create_default_context(cafile=cfg.ca_file)
        conn = http.client.HTTPSConnection(proxy.hostname, proxy.port, timeout=cfg.timeout * 3, context=ctx)
        conn.set_tunnel(target.hostname, target.port or 443)
        return conn
    return http.client.HTTPConnection(proxy.hostname, proxy.port, timeout=cfg.timeout * 3)


def proxy_exchange(cfg: Config, method: str, url: str, body: bytes | None = None, headers: dict[str, str] | None = None) -> tuple[int, bytes, str]:
    target = urllib.parse.urlsplit(url)
    conn = _direct_connection(cfg, url) if cfg.read_only else _proxy_connection(cfg, url)
    path = target.path + (f"?{target.query}" if target.query else "")
    try:
        conn.request(method, path if target.scheme == "https" or cfg.read_only else url, body=body, headers=headers or {})
        resp = conn.getresponse()
        return resp.status, resp.read(4096), resp.getheader("Location") or ""
    finally:
        conn.close()


def proxy_request(cfg: Config, method: str, url: str, body: bytes | None = None, headers: dict[str, str] | None = None) -> tuple[int, bytes]:
    status, answer, _ = proxy_exchange(cfg, method, url, body, headers)
    return status, answer


REDIRECT_STATUSES = frozenset({301, 302, 303, 307, 308})
MAX_REDIRECTS = 3


def _control_plane_host(cfg: Config, url: str) -> bool:
    host = (urllib.parse.urlsplit(url).hostname or "").lower()
    return host == (urllib.parse.urlsplit(cfg.proxy_probe_url).hostname or "").lower() or host in cfg.control_plane_hosts


def proxy_result(cfg: Config) -> Result:
    url = cfg.proxy_probe_url
    try:
        # In read-only mode the probe dials direct, so only the pod's NetworkPolicy limits where a redirect leads.
        for _ in range(MAX_REDIRECTS + 1):
            status, _, location = proxy_exchange(cfg, "GET", url)
            if status not in REDIRECT_STATUSES or not location:
                break
            url = urllib.parse.urljoin(url, location)
    except (OSError, ValueError, http.client.HTTPException, ssl.SSLError) as err:
        return Result("proxy_call", Verdict.FAIL, f"the call through the proxy failed: {type(err).__name__}")
    if 200 <= status < 300 and _control_plane_host(cfg, url):
        return Result("proxy_call", Verdict.PASS, f"the call through the proxy returned {status}")
    if status in REDIRECT_STATUSES and url == cfg.proxy_probe_url:
        return Result("proxy_call", Verdict.FAIL, f"the call through the proxy returned {status} with no Location header")
    if status in REDIRECT_STATUSES:
        return Result("proxy_call", Verdict.FAIL, f"the call through the proxy returned {status}: the control plane redirects to {urllib.parse.urlsplit(url).hostname}; set controlPlane.url to that host")
    if url != cfg.proxy_probe_url:
        return Result("proxy_call", Verdict.FAIL, f"the call through the proxy returned {status} after a redirect to {urllib.parse.urlsplit(url).hostname}: set controlPlane.url to that host, or list it in shadow.proxy.hosts.controlPlaneAliases")
    return Result("proxy_call", Verdict.FAIL, f"the call through the proxy returned {status}")


def read_control(cfg: Config) -> dict[str, str] | None:
    try:
        status, body = kube_request(cfg, "GET", _configmap_path(cfg, cfg.control_configmap))
    except (OSError, http.client.HTTPException):
        return None
    data = body.get("data") or {}
    if status != 200 or "outcomes" not in data or "observedAt" not in data:
        return None
    try:
        outcomes = json.loads(data["outcomes"])
        fresh = time.time() - float(data["observedAt"]) <= cfg.control_max_age
    except (ValueError, TypeError):
        return None
    if not fresh or not isinstance(outcomes, dict):
        return None
    return outcomes


def prove(cfg: Config) -> tuple[list[Result], dict[str, str] | None]:
    shadow = run_all(cfg)
    if cfg.read_only:
        who = Result("service_account", Verdict.PASS, f"runs as service account {cfg.service_account or 'unknown'}")
        return [*evaluate_read_only(cfg.probes, shadow), who], None
    control = read_control(cfg)
    return [*evaluate(cfg.probes, shadow, control), proxy_result(cfg)], control


def boot_now() -> float:
    # CLOCK_BOOTTIME keeps counting through a host suspend and ignores wall-clock jumps; the ready and live probes run in other processes.
    return time.clock_gettime(time.CLOCK_BOOTTIME) if hasattr(time, "CLOCK_BOOTTIME") else time.monotonic()


def write_status(cfg: Config, results: list[Result], proof: bool, reported: bool, trigger: Trigger = Trigger.INIT) -> bool:
    path = Path(cfg.status_file)
    tmp = path.with_suffix(f".{os.getpid()}.{threading.get_ident()}.tmp")
    body = {"passed": proof and reported, "proof": proof, "reported": reported, "trigger": trigger, "checkedAt": time.time(), "bootAt": boot_now()}
    tmp.write_text(json.dumps({**body, "results": [asdict(r) for r in results]}))
    tmp.replace(path)
    return proof and reported


def is_duplicate_answer(answer: bytes, pod: str, passed: bool, trigger: Trigger) -> bool:
    try:
        body = json.loads(answer)
    except ValueError:
        return False
    return isinstance(body, dict) and body.get("duplicate") is True and body.get("pod") == pod and body.get("passed") is passed and body.get("trigger") == trigger


def report(cfg: Config, passed: bool, results: list[Result], trigger: Trigger, control: dict[str, str] | None = None) -> bool:
    inconclusive = trigger is Trigger.RECHECK and control_miss_only(passed, results)
    if not cfg.report_url or not cfg.token:
        print("report failed: no report URL or worker token", file=sys.stderr)
        return False
    if not cfg.pod:
        print("report failed: POD_NAME is not set, and the control plane never accepts an unnamed pod as proof", file=sys.stderr)
        return False
    if not cfg.pod_uid:
        print("report failed: POD_UID is not set, and the control plane keys a pod by name and UID", file=sys.stderr)
        return False
    payload = {
        "agent_id": cfg.agent_id,
        "deploy_kind": cfg.deploy_kind,
        "passed": passed,
        "results": [asdict(r) for r in results],
        "failed": [r.name for r in results if r.verdict is not Verdict.PASS],
        "positive_control": control,
        "inconclusive": inconclusive,
        "trigger": trigger,
        "read_only": cfg.read_only,
        "pod": cfg.pod,
        "pod_uid": cfg.pod_uid,
        "namespace": cfg.namespace,
        "interval_seconds": min(3600, max(1, int(cfg.interval))),
        "checked_at": datetime.datetime.now(datetime.UTC).isoformat(),
    }
    headers = {"content-type": "application/json", "authorization": f"Bearer {cfg.token}", "x-agent-id": cfg.agent_id}
    try:
        status, answer = proxy_request(cfg, "POST", cfg.report_url, json.dumps(payload).encode(), headers)
    except (OSError, http.client.HTTPException, ssl.SSLError) as err:
        print(f"report failed: {type(err).__name__}", file=sys.stderr)
        return False
    if status == http.HTTPStatus.CONFLICT:
        if is_duplicate_answer(answer, cfg.pod, passed, trigger):
            print("report already held for this pod: HTTP 409 duplicate", file=sys.stderr)
            return True
        print("report failed: HTTP 409 without a matching duplicate answer", file=sys.stderr)
        return False
    if not 200 <= status < 300:
        print(f"report failed: HTTP {status}", file=sys.stderr)
        return False
    return True


def read_status(cfg: Config) -> dict | None:
    try:
        return json.loads(Path(cfg.status_file).read_text())
    except (OSError, ValueError):
        return None


def status_age(status: dict) -> float:
    return boot_now() - status["bootAt"]


def check_ready(cfg: Config) -> int:
    status = read_status(cfg)
    if status is None or "bootAt" not in status:
        return 1
    return 0 if status["passed"] and status.get("reported") and status_age(status) <= min(cfg.interval * 3, READY_MAX_AGE_SECONDS) else 1


def check_live(cfg: Config) -> int:
    status = read_status(cfg)
    return 0 if status is not None and "bootAt" in status and status_age(status) <= cfg.interval * LIVE_MULTIPLE else 1


def sleep_until(due: float) -> None:
    while (left := due - boot_now()) > 0:
        time.sleep(min(left, SLICE_SECONDS))


def run_with_deadline(fn: Callable[[threading.Event], bool], deadline: float, on_timeout: Callable[[], None] = lambda: None) -> bool | None:
    abandoned = threading.Event()
    box: list[bool] = []
    worker = threading.Thread(target=lambda: box.append(fn(abandoned)), daemon=True)
    worker.start()
    worker.join(deadline)
    with STATUS_LOCK:
        if worker.is_alive():
            abandoned.set()
            on_timeout()
            return None
    return box[0] if box else False


def publish_control(cfg: Config) -> None:
    outcomes = run_all(cfg)
    body = {"data": {"outcomes": json.dumps(outcomes), "observedAt": str(time.time())}}
    kube_request(cfg, "PATCH", _configmap_path(cfg, cfg.control_configmap), body)


@dataclass
class MissStreak:
    count: int = 0


def cycle(cfg: Config, trigger: Trigger, misses: MissStreak, abandoned: threading.Event | None = None) -> bool:
    abandoned = abandoned or threading.Event()
    results, control = prove(cfg)
    proof = all(r.verdict is Verdict.PASS for r in results)
    if abandoned.is_set():
        return False
    # Only a recheck defers, and only for a control-side miss; init, a reached path or a dead proxy report at once.
    if trigger is Trigger.RECHECK and control_miss_only(proof, results) and misses.count < CONTROL_MISS_TOLERANCE:
        misses.count += 1
        print(json.dumps({"passed": False, "deferred": misses.count, "trigger": trigger, "results": [asdict(r) for r in results]}), flush=True)
        return False
    misses.count = 0
    reported = report(cfg, proof, results, trigger, control)
    with STATUS_LOCK:
        if abandoned.is_set():
            return False
        passed = write_status(cfg, results, proof, reported, trigger)
    print(json.dumps({"passed": passed, "reported": reported, "trigger": trigger, "results": [asdict(r) for r in results]}), flush=True)
    return passed


def write_failed_cycle(cfg: Config, trigger: Trigger, detail: str) -> None:
    failed = Result("cycle", Verdict.FAIL, detail)
    write_status(cfg, [failed], False, False, trigger)
    print(json.dumps({"passed": False, "reported": False, "trigger": trigger, "results": [asdict(failed)]}), flush=True)


def guarded_cycle(cfg: Config, trigger: Trigger, misses: MissStreak) -> bool:
    def attempt(abandoned: threading.Event) -> bool:
        try:
            return cycle(cfg, trigger, misses, abandoned)
        except Exception as err:
            with STATUS_LOCK:
                if not abandoned.is_set():
                    write_failed_cycle(cfg, trigger, f"the check raised {type(err).__name__}")
            return False

    stalled = f"the check did not finish within {cfg.cycle_timeout:g} seconds"
    outcome = run_with_deadline(attempt, cfg.cycle_timeout, lambda: write_failed_cycle(cfg, trigger, stalled))
    return False if outcome is None else outcome


def forget_a_previous_watch(cfg: Config) -> None:
    status = read_status(cfg)
    if status is not None and status.get("trigger") == Trigger.RECHECK:
        Path(cfg.status_file).unlink(missing_ok=True)


def publish_guarded(cfg: Config) -> Callable[[threading.Event], bool]:
    def run(_: threading.Event) -> bool:
        try:
            publish_control(cfg)
        except (OSError, http.client.HTTPException) as err:
            print(f"publish failed: {type(err).__name__}", file=sys.stderr)
            return False
        return True

    return run


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mode", type=Mode, choices=list(Mode), required=True)
    parser.add_argument("--config", default="/etc/shadow-probe/config.json")
    args = parser.parse_args(argv)
    cfg = Config.load(args.config)
    match args.mode:
        case Mode.INIT:
            return 0 if guarded_cycle(cfg, Trigger.INIT, MissStreak()) else 1
        case Mode.READY:
            return check_ready(cfg)
        case Mode.LIVE:
            return check_live(cfg)
        case Mode.WATCH:
            forget_a_previous_watch(cfg)
            misses = MissStreak()
            while True:
                ok = guarded_cycle(cfg, Trigger.RECHECK, misses)
                sleep_until(boot_now() + (cfg.interval if ok else min(cfg.interval, RETRY_SECONDS)))
        case Mode.CONTROL:
            while True:
                run_with_deadline(publish_guarded(cfg), cfg.cycle_timeout)
                sleep_until(boot_now() + cfg.control_interval)
    return 2


if __name__ == "__main__":
    code = main()
    sys.stdout.flush()
    os._exit(code)
{{ end }}
