{{- define "agentops-shadow.file.vpc-cni-check" -}}import json
import os
import ssl
import sys
import urllib.error
import urllib.request
from enum import StrEnum
from pathlib import Path

SA_DIR = Path("/var/run/secrets/kubernetes.io/serviceaccount")
DS_PATH = "/apis/apps/v1/namespaces/kube-system/daemonsets/aws-node"


class Policy(StrEnum):
    AUTO = "auto"
    REQUIRE = "require"


def problems(daemonset: dict) -> list[str]:
    containers = daemonset["spec"]["template"]["spec"]["containers"]
    env = {e["name"]: e.get("value", "") for c in containers if c["name"] == "aws-node" for e in c.get("env", [])}
    found = []
    if env.get("ENABLE_NETWORK_POLICY", "false").lower() != "true":
        found.append("ENABLE_NETWORK_POLICY is not true on the aws-node DaemonSet")
    if env.get("NETWORK_POLICY_ENFORCING_MODE", "standard").lower() != "strict":
        found.append("NETWORK_POLICY_ENFORCING_MODE is not strict on the aws-node DaemonSet")
    return found


def fetch(host: str, port: str) -> dict | None:
    ctx = ssl.create_default_context(cafile=str(SA_DIR / "ca.crt"))
    req = urllib.request.Request(
        f"https://{host}:{port}{DS_PATH}", headers={"authorization": f"Bearer {(SA_DIR / 'token').read_text().strip()}"}
    )
    try:
        with urllib.request.urlopen(req, context=ctx, timeout=10) as resp:
            return json.load(resp)
    except urllib.error.HTTPError as err:
        if err.code == 404:
            return None
        raise


def verdict(daemonset: dict | None, policy: Policy) -> tuple[int, str]:
    if daemonset is None:
        if policy is Policy.REQUIRE:
            return 1, "the aws-node DaemonSet is missing, so the AWS VPC CNI is not running"
        return 0, "no aws-node DaemonSet: not the AWS VPC CNI, so the probe decides"
    found = problems(daemonset)
    if found:
        return 1, "; ".join(found)
    return 0, "the AWS VPC CNI runs network policy in strict mode"


def main(argv: list[str]) -> int:
    code, message = verdict(fetch(os.environ["KUBERNETES_SERVICE_HOST"], os.environ["KUBERNETES_SERVICE_PORT"]), Policy(argv[1]))
    print(message, file=sys.stderr if code else sys.stdout)
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv))
{{ end }}
