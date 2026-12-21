# frink-throttle

nginx proxy between the GKE Gateway and the KACE-deployed QLever servers
(`/federation` and every `/<kg>`), plus the Cloud Armor attachment for it.

## Limits (per client IP)

| Limit | Plain | `Accept-Encoding: gzip` | Stops |
|---|---|---|---|
| requests/min (`limit_req`) | 30, burst 10 | 300, burst 100 | page-by-page crawls |
| bytes/s per request (`limit_rate`) | 512 KB/s | 5 MB/s | one query streaming GBs |
| concurrent requests (`limit_conn`) | 2 | 20 | splitting a download to dodge the speed cap |

Plus `limits.podMaxConn` (30) concurrent requests per pod across all clients, which is
what bounds the temp disk. Over any limit: `429` with `Retry-After: 30` and the body
`rate limited by frink-throttle`. QLever's own `429` (its query-timeout status) passes
through unchanged and has no such body. `/healthz` is never limited.

**Who the client is.** The GCP load balancer appends `<client-ip>,<lb-ip>` to
`X-Forwarded-For`, so nginx keys on the second-to-last entry. The last entry is the LB
itself; keying on it would put every client in one bucket. The first entry is
client-supplied, so keying on it would let clients spoof. Every access-log line
starts with the IP nginx keyed on and ends with the raw header, so this can be checked
on live traffic.

**Exemptions.** Sources listed in `exemptCidrs` skip every limit except the per-pod
cap. On GKE that list holds Cloud NAT `frink-nat`'s address. Both MCP servers
(`/okn-mcp`, `/okn-mcp-dev`) call the public URL from inside the cluster, so all of
their users would otherwise share one plain-tier bucket. The exemption also covers
every other in-cluster caller of the public URL, including the federation server's
own `SERVICE` fetches. `frink-nat` is `AUTO_ONLY`, so GCP can change or add
addresses. If the log shows `34.150.191.235` replaced by another address with
`exempt=0`, update `gcp-values.yaml` and `EXEMPT_IPS` in
`gcp/armor/create-armor-policy.sh` together. Pinning the NAT to a reserved static
address (`MANUAL_ONLY`) ends this.

**Cloud Armor** (`gateway.armorPolicy`) is the coarse edge layer: deny-list, scanner
detection, the same NAT exemption, and a per-IP backstop at about 10x these limits.
It cannot limit bandwidth or concurrency; nginx does that.

## Routing
`/federation[/...]` goes to the federation Service. `/<kg>[/...]` goes to the KEDA
interceptor with `Host: <kg>.qlever.frink.internal`, which is the key each KG's
HTTPScaledObject matches on. This mirrors the rewrite in KACE's `qlever/httproute.j2`,
so any KG works with no change here. KEDA scaling is unaffected: the interceptor sees
the same Host as before, and requests rejected with 429 never reach it.

## Rollout (GKE, namespace `frink`)

1. **Armor, preview.** Run `gcp/armor/create-armor-policy.sh`. Optionally attach the
   policy to the federation backend's GCPBackendPolicy to preview it on real traffic.
2. **Proxy, no production traffic.** Validate against the real API first:

       helm template frink-throttle charts/frink-throttle -n frink -f charts/frink-throttle/gcp-values.yaml \
         --set canary.enabled=true | kubectl apply -n frink --dry-run=server -f -
       helm upgrade --install frink-throttle charts/frink-throttle -n frink -f charts/frink-throttle/gcp-values.yaml \
         --set canary.enabled=true

   Then test through `https://apps.okn.us/throttle-canary/<kg or federation>/sparql`.
   Check that the first field of the access log is your own IP.
3. **Repoint production routes.** Run KACE `scripts/repoint_routes_to_throttle.py`:
   `--only federation` first, then KGs in batches. `--revert --apply` undoes it.
4. **KACE.** Deploy KACE with `throttle_enabled: "true"`. Until then, a KG redeploy
   re-renders its route back to the interceptor and leaves it unthrottled.
5. Turn the canary off. Enforce Armor with `PREVIEW=false`.

## Watch
- `exempt=0` from what should be the NAT means the NAT address changed (see above).
- Evicted pods (`kubectl -n frink get events --field-selector reason=Evicted`) mean the
  disk bound is wrong for Autopilot. The chart refuses to render
  `podMaxConn x proxyTempFileMaxMB` above `tempSizeGi - 1`.
