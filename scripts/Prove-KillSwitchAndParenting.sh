#!/usr/bin/env bash
# Evidence that (1) Contoso:Trace:Enabled=false removes business spans without a rebuild and
# (2) spans after an awaited async business call are parented to the transaction, not to the async span.
# Runs the VM trigger over gcloud ssh, then queries Elasticsearch. Prints counts only, never secrets.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/scripts/load_env.sh"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin:/Users/darklord/Downloads/google-cloud-sdk/bin:${PATH:-}"

ZONE="${GCP_ZONE:-me-central1-a}"
VM="${VM_NAME:-dotnet-apm-lab}"
OUT="$ROOT/results/nuget-zero-code"
mkdir -p "$OUT"

gcloud compute scp "$ROOT/scripts/Trigger-KillSwitchTraces.ps1" "$VM:/lab/src/scripts/" --zone="$ZONE" --quiet
gcloud compute ssh "$VM" --zone="$ZONE" \
  --command="powershell -NoProfile -ExecutionPolicy Bypass -File C:\\lab\\src\\scripts\\Trigger-KillSwitchTraces.ps1" \
  | tee "$OUT/killswitch-trigger.log"

TID_ON=$(grep -oE 'TID_ON=[A-Za-z0-9-]+' "$OUT/killswitch-trigger.log" | cut -d= -f2)
TID_OFF=$(grep -oE 'TID_OFF=[A-Za-z0-9-]+' "$OUT/killswitch-trigger.log" | cut -d= -f2)
TID_BACK=$(grep -oE 'TID_RESTORED=[A-Za-z0-9-]+' "$OUT/killswitch-trigger.log" | cut -d= -f2)
[[ -n "$TID_ON" && -n "$TID_OFF" && -n "$TID_BACK" ]]
echo "Waiting 45s for ingest..."
sleep 45

ES="$ES_URL"
if [[ "$ES" == *ingest* ]]; then ES="${ES/ingest./es.}"; ES="${ES%/_es}"; fi
export ES ES_API_KEY TID_ON TID_OFF TID_BACK OUT

python3 - <<'PY'
import json, os, ssl, urllib.request

ES, KEY, OUT = os.environ["ES"].rstrip("/"), os.environ["ES_API_KEY"], os.environ["OUT"]

def search(body):
    req = urllib.request.Request(f"{ES}/traces-apm*/_search", data=json.dumps(body).encode(),
        method="POST", headers={"Authorization": f"ApiKey {KEY}", "Content-Type": "application/json"})
    with urllib.request.urlopen(req, context=ssl.create_default_context(), timeout=60) as r:
        return json.loads(r.read())

def trace_docs(tid):
    tx = search({"size": 1, "query": {"bool": {"must": [
        {"range": {"@timestamp": {"gte": "now-30m"}}},
        {"term": {"processor.event": "transaction"}},
        {"term": {"labels.tracking_id": tid}}]}},
        "_source": ["trace.id", "transaction.id"]})["hits"]["hits"]
    if not tx:
        return None, None, []
    src = tx[0]["_source"]
    trace_id, tx_id = src["trace"]["id"], src["transaction"]["id"]
    spans = search({"size": 500, "query": {"bool": {"must": [
        {"term": {"trace.id": trace_id}}, {"term": {"processor.event": "span"}}]}},
        "_source": ["span.id", "span.name", "span.type", "span.subtype", "parent.id", "transaction.id",
                    "service.name"]})["hits"]["hits"]
    return trace_id, tx_id, [h["_source"] for h in spans]

result, ok = {}, True
for label, tid in (("on", os.environ["TID_ON"]), ("off", os.environ["TID_OFF"]), ("restored", os.environ["TID_BACK"])):
    trace_id, tx_id, spans = trace_docs(tid)
    shipments_tx_spans = [s for s in spans if s.get("transaction", {}).get("id") == tx_id]
    business = [s for s in shipments_tx_spans if s.get("span", {}).get("subtype") == "business"]
    result[label] = {"tracking_id": tid, "trace_found": trace_id is not None,
                     "business_spans": len(business), "all_spans": len(shipments_tx_spans)}
    print(f"{label:9} tid={tid} trace_found={trace_id is not None} business_spans={len(business)} all_spans={len(shipments_tx_spans)}")
    if label in ("on", "restored") and len(business) == 0: ok = False
    if label == "off" and (trace_id is None or len(business) != 0): ok = False

    # Parenting check on the enabled run: outbound HTTP spans after the awaited CreateQuoteAsync
    # must not be children of the CreateQuoteAsync span.
    if label == "on" and trace_id:
        quote = [s for s in business if s["span"]["name"].endswith("CreateQuoteAsync")]
        http = [s for s in shipments_tx_spans if s.get("span", {}).get("type") == "external"]
        quote_ids = {s["span"]["id"] for s in quote}
        leaked = [s["span"]["name"] for s in http if s.get("parent", {}).get("id") in quote_ids]
        result["parenting"] = {"create_quote_spans": len(quote), "http_spans": len(http),
                               "http_parented_to_async_span": leaked}
        print(f"parenting create_quote_spans={len(quote)} http_spans={len(http)} leaked={leaked}")
        if leaked: ok = False

result["verdict"] = "KILL_SWITCH_AND_PARENTING_OK" if ok else "CHECK_FAILED"
with open(os.path.join(OUT, "killswitch-spans.json"), "w") as f:
    json.dump(result, f, indent=2)
print(result["verdict"])
if not ok:
    raise SystemExit(1)
PY
