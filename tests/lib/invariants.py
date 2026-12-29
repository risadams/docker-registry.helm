#!/usr/bin/env python
"""Structural invariant checks over rendered Helm manifests.

Validates properties that kubeconform's schema pass cannot express, e.g.:
  - every namespaced object has metadata.name
  - workloads carry the Kubernetes recommended labels
  - a workload's selector.matchLabels is a subset of its pod template labels
    (a mismatch silently breaks rollouts and is immutable post-install)
  - every volumeMount refers to a volume the pod defines
  - a HorizontalPodAutoscaler targets a workload in the same render
  - a Service does not select garbage-collection (CronJob) pods

Usage: invariants.py <rendered.yaml> [<rendered.yaml> ...]
Exits non-zero if any invariant is violated.
"""
import io
import sys
import yaml

RECOMMENDED = {"app.kubernetes.io/name", "app.kubernetes.io/instance"}
WORKLOADS = {"Deployment", "StatefulSet"}

errors = []


def check_doc(doc, src):
    if not isinstance(doc, dict) or "kind" not in doc:
        return
    kind = doc.get("kind")
    md = doc.get("metadata", {}) or {}
    name = md.get("name")
    if not name:
        errors.append(f"{src}: {kind} missing metadata.name")
        return
    ref = f"{src}: {kind}/{name}"

    labels = md.get("labels", {}) or {}
    if kind in WORKLOADS | {"Service"}:
        missing = RECOMMENDED - set(labels)
        if missing:
            errors.append(f"{ref}: missing recommended labels {sorted(missing)}")

    if kind in WORKLOADS:
        spec = doc.get("spec", {}) or {}
        sel = (spec.get("selector", {}) or {}).get("matchLabels", {}) or {}
        pod_labels = (
            ((spec.get("template", {}) or {}).get("metadata", {}) or {}).get("labels", {})
            or {}
        )
        if not sel:
            errors.append(f"{ref}: empty selector.matchLabels")
        for k, v in sel.items():
            if pod_labels.get(k) != v:
                errors.append(
                    f"{ref}: selector {k}={v!r} not matched in pod template labels"
                )


def pod_template(doc):
    spec = doc.get("spec", {}) or {}
    if doc.get("kind") == "CronJob":
        return spec["jobTemplate"]["spec"]["template"]
    return spec.get("template") if doc.get("kind") in WORKLOADS else None


def check_render(docs, src):
    """Checks that need every object of one render."""
    objects = {(d.get("kind"), (d.get("metadata") or {}).get("name")) for d in docs}
    selectors = [
        (d["metadata"]["name"], d["spec"].get("selector") or {})
        for d in docs
        if d.get("kind") == "Service"
    ]
    for doc in docs:
        ref = f"{src}: {doc.get('kind')}/{(doc.get('metadata') or {}).get('name')}"
        if doc.get("kind") == "HorizontalPodAutoscaler":
            target = doc["spec"]["scaleTargetRef"]
            if (target["kind"], target["name"]) not in objects:
                errors.append(f"{ref}: target {target['kind']}/{target['name']} is not rendered")
        template = pod_template(doc)
        if not template:
            continue
        pod = template["spec"]
        volumes = {v["name"] for v in pod.get("volumes") or []}
        volumes |= {
            c["metadata"]["name"] for c in doc["spec"].get("volumeClaimTemplates") or []
        }
        for c in (pod.get("initContainers") or []) + pod["containers"]:
            for m in c.get("volumeMounts") or []:
                if m["name"] not in volumes:
                    errors.append(f"{ref}: container {c['name']} mounts undefined volume {m['name']!r}")
        if doc["kind"] == "CronJob":
            labels = (template.get("metadata") or {}).get("labels") or {}
            for name, sel in selectors:
                if sel and sel.items() <= labels.items():
                    errors.append(f"{ref}: pods are selected by Service/{name}")


def main(paths):
    doc_count = 0
    for p in paths:
        with io.open(p, encoding="utf-8") as fh:
            src = p.replace("\\", "/").split("/")[-1]
            docs = [d for d in yaml.safe_load_all(fh) if d]
            for doc in docs:
                doc_count += 1
                check_doc(doc, src)
            check_render(docs, src)
    if errors:
        print(f"invariant violations ({len(errors)}):")
        for e in errors:
            print(f"  - {e}")
        return 1
    print(f"invariants OK across {doc_count} manifests in {len(paths)} renders")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
