# 19. Separate labels for garbage-collection pods; one replica in StatefulSet mode

Date: 2026-12-29

## Status

Accepted

## Context

The garbage-collection CronJob's pods carried the same `app` + `release` labels as
the registry pods. The Service, PodDisruptionBudget and PodMonitor select on those
labels, and the job pod has no readiness probe, so it became a Service endpoint
while it ran even though it serves nothing on port 5000 (#61).

In StatefulSet mode the CronJob also mounted a `data` volume that was never
defined, because that volume comes from `volumeClaimTemplates` (#62).

## Decision

- Garbage-collection pods get `app: <name>-garbage-collector` and keep `release`.
  The workload selector labels stay as they are (ADR
  [0002](0002-recommended-labels-immutable-selectors.md)).
- In StatefulSet mode with persistence and filesystem storage, the CronJob mounts
  the claim of replica 0. With more than one replica, or autoscaling, the chart
  fails to render: a job can mount only one of the per-replica volumes, and
  collecting just one would leave the others growing unnoticed.

## Consequences

- Registry traffic no longer reaches garbage-collection pods.
- Anything outside the chart that matched these pods by `app`, such as a
  NetworkPolicy, must also match the new label.
- The refused combination could not be installed before, since Kubernetes rejects a
  pod with an undefined volume, so no working release is affected.
