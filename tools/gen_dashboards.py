#!/usr/bin/env python3
"""Generate the Grafana dashboards shipped in charts/llm-stack/dashboards/.

Edit the panel lists below and re-run:  python3 tools/gen_dashboards.py
`__NAMESPACE__` is replaced with the Helm release namespace at install time.
"""

import json
import pathlib

OUT = pathlib.Path(__file__).resolve().parents[1] / "charts" / "llm-stack" / "dashboards"
DS = {"type": "prometheus", "uid": "${datasource}"}
NS = 'namespace="$namespace"'


class Board:
    def __init__(self, uid: str, title: str, tags: list[str]):
        self.uid, self.title, self.tags = uid, title, tags
        self.panels: list[dict] = []
        self.y = 0
        self.x = 0
        self.row_h = 0
        self.next_id = 1

    def _place(self, w: int, h: int) -> dict:
        if self.x + w > 24:
            self.x, self.y = 0, self.y + self.row_h
            self.row_h = 0
        pos = {"x": self.x, "y": self.y, "w": w, "h": h}
        self.x += w
        self.row_h = max(self.row_h, h)
        return pos

    def _id(self) -> int:
        self.next_id += 1
        return self.next_id - 1

    def row(self, title: str) -> None:
        if self.x:
            self.x, self.y = 0, self.y + self.row_h
        self.panels.append({"type": "row", "title": title, "id": self._id(), "collapsed": False,
                            "gridPos": {"x": 0, "y": self.y, "w": 24, "h": 1}, "panels": []})
        self.y += 1
        self.row_h = 0

    def text(self, content: str, w: int = 24, h: int = 3) -> None:
        self.panels.append({"type": "text", "title": "", "id": self._id(), "gridPos": self._place(w, h),
                            "options": {"mode": "markdown", "content": content}})

    def stat(self, title: str, expr: str, unit: str = "short", w: int = 4, h: int = 4, desc: str = "",
             mappings: list | None = None, thresholds: list | None = None) -> None:
        steps = thresholds or [{"color": "green", "value": None}]
        self.panels.append({
            "type": "stat", "title": title, "description": desc, "id": self._id(), "datasource": DS,
            "gridPos": self._place(w, h),
            "fieldConfig": {"defaults": {"unit": unit, "mappings": mappings or [],
                                         "thresholds": {"mode": "absolute", "steps": steps}},
                            "overrides": []},
            "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
                        "colorMode": "value", "graphMode": "area", "justifyMode": "auto", "textMode": "auto"},
            "targets": [{"refId": "A", "expr": expr, "datasource": DS, "instant": False}],
        })

    def ts(self, title: str, targets: list[tuple[str, str]], unit: str = "short", w: int = 12, h: int = 8,
           desc: str = "", stack: bool = False) -> None:
        custom = {"lineWidth": 1, "fillOpacity": 10, "showPoints": "never", "spanNulls": True}
        if stack:
            custom["stacking"] = {"mode": "normal", "group": "A"}
        self.panels.append({
            "type": "timeseries", "title": title, "description": desc, "id": self._id(), "datasource": DS,
            "gridPos": self._place(w, h),
            "fieldConfig": {"defaults": {"unit": unit, "custom": custom}, "overrides": []},
            "options": {"legend": {"displayMode": "list", "placement": "bottom", "showLegend": True},
                        "tooltip": {"mode": "multi", "sort": "desc"}},
            "targets": [{"refId": chr(65 + i), "expr": e, "legendFormat": legend, "datasource": DS}
                        for i, (e, legend) in enumerate(targets)],
        })

    def to_json(self) -> dict:
        return {
            "uid": self.uid, "title": self.title, "tags": self.tags, "timezone": "browser",
            "schemaVersion": 39, "version": 1, "editable": True, "refresh": "10s",
            "time": {"from": "now-1h", "to": "now"},
            "templating": {"list": [
                {"name": "datasource", "label": "Data source", "type": "datasource", "query": "prometheus",
                 "hide": 0, "current": {}},
                {"name": "namespace", "type": "constant", "query": "__NAMESPACE__", "hide": 2,
                 "current": {"text": "__NAMESPACE__", "value": "__NAMESPACE__"}},
            ]},
            "annotations": {"list": []},
            "panels": self.panels,
        }


def q(metric: str, quantile: float, extra: str = "") -> str:
    return (f"histogram_quantile({quantile}, sum by (le) (rate({metric}_bucket{{{NS}{extra}}}[1m])))")


def vllm_board() -> Board:
    b = Board("llm-vllm-serving", "vLLM Serving & Autoscaling", ["llm", "vllm", "keda"])
    b.row("Overview")
    b.stat("vLLM replicas ready", f'sum(kube_deployment_status_replicas_ready{{{NS},deployment="vllm"}}) or vector(0)')
    b.stat("GPU nodes", 'count(kube_node_labels{label_cloud_google_com_gke_accelerator!=""}) or vector(0)',
           desc="Nodes with an accelerator label (kube-state-metrics allowlist).")
    b.stat("Requests running", f"sum(vllm:num_requests_running{{{NS}}}) or vector(0)")
    b.stat("Requests waiting", f"sum(vllm:num_requests_waiting{{{NS}}}) or vector(0)",
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 4},
                       {"color": "red", "value": 16}])
    b.stat("KV cache (max)", f"max(vllm:kv_cache_usage_perc{{{NS}}}) or vector(0)", unit="percentunit",
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.8},
                       {"color": "red", "value": 0.95}])
    b.stat("Output tokens/s", f"sum(rate(vllm:generation_tokens_total{{{NS}}}[1m])) or vector(0)")

    b.row("Autoscaling: KEDA -> HPA -> cluster autoscaler")
    b.ts("Replicas and GPU nodes", [
        (f'max(kube_horizontalpodautoscaler_status_desired_replicas{{{NS},horizontalpodautoscaler=~"keda-hpa-vllm.*"}})',
         "HPA desired"),
        (f'sum(kube_deployment_status_replicas{{{NS},deployment="vllm"}})', "pods (any state)"),
        (f'sum(kube_deployment_status_replicas_ready{{{NS},deployment="vllm"}})', "pods ready"),
        (f'sum(kube_pod_status_phase{{{NS},pod=~"vllm-.*",phase="Pending"}})', "pods pending (waiting for a node)"),
        ('count(kube_node_labels{label_cloud_google_com_gke_accelerator!=""})', "GPU nodes"),
    ], desc="Scale-up path: queue grows -> HPA desired rises -> pod Pending -> new Spot L4 node -> pod ready.")
    b.ts("KEDA trigger values", [
        (f"keda_scaler_metrics_value{{{NS}}}", "{{metric}}"),
    ], desc="What KEDA reads from Prometheus for each trigger (queue-depth, kv-cache, in-flight).")
    b.ts("Running vs waiting requests (per pod)", [
        (f"sum by (pod) (vllm:num_requests_running{{{NS}}})", "running {{pod}}"),
        (f"sum by (pod) (vllm:num_requests_waiting{{{NS}}})", "waiting {{pod}}"),
    ])
    b.ts("KV-cache usage (per pod)", [
        (f"max by (pod) (vllm:kv_cache_usage_perc{{{NS}}})", "{{pod}}"),
    ], unit="percentunit")

    b.row("Latency (user-facing SLOs)")
    b.ts("Time to first token", [
        (q("vllm:time_to_first_token_seconds", 0.5), "p50"),
        (q("vllm:time_to_first_token_seconds", 0.95), "p95"),
    ], unit="s")
    b.ts("Inter-token latency", [
        (q("vllm:inter_token_latency_seconds", 0.5), "p50"),
        (q("vllm:inter_token_latency_seconds", 0.95), "p95"),
    ], unit="s")
    b.ts("End-to-end request latency", [
        (q("vllm:e2e_request_latency_seconds", 0.5), "p50"),
        (q("vllm:e2e_request_latency_seconds", 0.95), "p95"),
    ], unit="s")
    b.ts("Where time goes (p95)", [
        (q("vllm:request_queue_time_seconds", 0.95), "queue"),
        (q("vllm:request_prefill_time_seconds", 0.95), "prefill"),
        (q("vllm:request_decode_time_seconds", 0.95), "decode"),
    ], unit="s", desc="Rising queue time = need more replicas. Rising decode time = the GPU itself is the bottleneck.")

    b.row("Throughput & efficiency")
    b.ts("Tokens/s", [
        (f"sum(rate(vllm:prompt_tokens_total{{{NS}}}[1m]))", "prompt"),
        (f"sum(rate(vllm:generation_tokens_total{{{NS}}}[1m]))", "generation"),
    ])
    b.ts("Finished requests/s by reason", [
        (f"sum by (finished_reason) (rate(vllm:request_success_total{{{NS}}}[1m]))", "{{finished_reason}}"),
    ], desc="Lots of 'length' = max_tokens is cutting answers short.")
    b.ts("Prefix-cache hit ratio", [
        (f"sum(rate(vllm:prefix_cache_hits_total{{{NS}}}[5m])) / clamp_min(sum(rate(vllm:prefix_cache_queries_total{{{NS}}}[5m])), 1)",
         "hit ratio"),
    ], unit="percentunit")
    b.ts("Engine preemptions/s (KV-cache pressure)", [
        (f"sum(rate(vllm:num_preemptions_total{{{NS}}}[5m]))", "preemptions/s"),
    ], desc="vLLM evicting and recomputing requests because the KV cache is full. Not Spot preemption.")

    b.row("Pods & nodes: cold start, Spot, resources")
    b.ts("Pod time from creation to ready (cold start)", [
        (f'max by (pod) (kube_pod_status_ready_time{{{NS},pod=~"vllm-.*"}} - kube_pod_created{{{NS},pod=~"vllm-.*"}})',
         "{{pod}}"),
    ], unit="s", desc="Includes waiting for a Spot node, image pull, weight streaming, FP8 quantization and CUDA graph capture.")
    b.ts("GPU nodes by Spot / zone", [
        ('count by (label_cloud_google_com_gke_spot, label_topology_kubernetes_io_zone) '
         '(kube_node_labels{label_cloud_google_com_gke_accelerator!=""})',
         "spot={{label_cloud_google_com_gke_spot}} {{label_topology_kubernetes_io_zone}}"),
    ], stack=True)
    b.ts("vLLM container restarts (10m)", [
        (f'sum by (pod) (increase(kube_pod_container_status_restarts_total{{{NS},container="vllm"}}[10m]))', "{{pod}}"),
    ])
    b.ts("vLLM pod CPU / memory", [
        (f'sum by (pod) (rate(container_cpu_usage_seconds_total{{{NS},container="vllm"}}[1m]))', "cpu cores {{pod}}"),
        (f'sum by (pod) (container_memory_working_set_bytes{{{NS},container="vllm"}}) / 2^30', "memory GiB {{pod}}"),
    ])
    return b


def litellm_board() -> Board:
    b = Board("llm-litellm-gateway", "LiteLLM Gateway", ["llm", "litellm"])
    b.text("If these panels are empty, open LiteLLM's `/metrics/` endpoint: some LiteLLM versions only expose "
           "Prometheus metrics with an Enterprise license (you'll see `litellm_not_a_premium_user_metric`). "
           "The vLLM dashboard still covers the serving path.", h=3)
    b.row("Overview")
    b.stat("Requests/s", "sum(rate(litellm_proxy_total_requests_metric_total[1m])) or vector(0)", w=6)
    b.stat("Failed requests/s", "sum(rate(litellm_proxy_failed_requests_metric_total[1m])) or vector(0)", w=6,
           thresholds=[{"color": "green", "value": None}, {"color": "red", "value": 0.01}])
    b.stat("Error ratio (5m)",
           "(sum(rate(litellm_proxy_failed_requests_metric_total[5m])) or vector(0)) / "
           "clamp_min(sum(rate(litellm_proxy_total_requests_metric_total[5m])), 0.001)",
           unit="percentunit", w=6,
           thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.01},
                       {"color": "red", "value": 0.05}])
    b.stat("Deployment state", "max(litellm_deployment_state) or vector(0)", w=6,
           desc="0 = healthy, 1 = partial outage, 2 = complete outage",
           mappings=[{"type": "value", "options": {
               "0": {"text": "healthy", "color": "green"},
               "1": {"text": "partial outage", "color": "orange"},
               "2": {"text": "outage", "color": "red"}}}])

    b.row("Traffic & errors")
    b.ts("Requests/s by model", [
        ("sum by (requested_model) (rate(litellm_proxy_total_requests_metric_total[1m]))", "{{requested_model}}"),
    ])
    b.ts("Failures/s by exception", [
        ("sum by (exception_class, exception_status) (rate(litellm_proxy_failed_requests_metric_total[1m]))",
         "{{exception_class}} {{exception_status}}"),
    ])
    b.ts("Upstream (vLLM) responses/s", [
        ("sum(rate(litellm_deployment_success_responses_total[1m]))", "success"),
        ("sum(rate(litellm_deployment_failure_responses_total[1m]))", "failure"),
    ])
    b.ts("Deployment cooldowns (5m)", [
        ("sum(increase(litellm_deployment_cooled_down_total[5m]))", "cooldowns"),
    ], desc="LiteLLM took the vLLM backend out of rotation after repeated failures (e.g. scaled to zero or Spot-preempted).")

    b.row("Latency")
    b.ts("Total latency through the gateway", [
        ("histogram_quantile(0.5, sum by (le) (rate(litellm_request_total_latency_metric_bucket[1m])))", "p50"),
        ("histogram_quantile(0.95, sum by (le) (rate(litellm_request_total_latency_metric_bucket[1m])))", "p95"),
    ], unit="s")
    b.ts("Upstream (vLLM) latency", [
        ("histogram_quantile(0.5, sum by (le) (rate(litellm_llm_api_latency_metric_bucket[1m])))", "p50"),
        ("histogram_quantile(0.95, sum by (le) (rate(litellm_llm_api_latency_metric_bucket[1m])))", "p95"),
    ], unit="s", desc="Gateway overhead = total latency minus upstream latency.")
    b.ts("Time to first token via gateway", [
        ("histogram_quantile(0.5, sum by (le) (rate(litellm_llm_api_time_to_first_token_metric_bucket[1m])))", "p50"),
        ("histogram_quantile(0.95, sum by (le) (rate(litellm_llm_api_time_to_first_token_metric_bucket[1m])))", "p95"),
    ], unit="s")
    b.ts("Tokens/s", [
        ("sum(rate(litellm_input_tokens_metric_total[1m])) or sum(rate(litellm_input_tokens_total[1m]))", "input"),
        ("sum(rate(litellm_output_tokens_metric_total[1m])) or sum(rate(litellm_output_tokens_total[1m]))", "output"),
    ])

    b.row("Gateway pod")
    b.ts("LiteLLM CPU / memory", [
        (f'sum(rate(container_cpu_usage_seconds_total{{{NS},container="litellm"}}[1m]))', "cpu cores"),
        (f'sum(container_memory_working_set_bytes{{{NS},container="litellm"}}) / 2^30', "memory GiB"),
    ], w=24)
    return b


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    for name, board in (("vllm-serving.json", vllm_board()), ("litellm-gateway.json", litellm_board())):
        (OUT / name).write_text(json.dumps(board.to_json(), indent=2) + "\n")
        print(f"wrote {OUT / name} ({len(board.panels)} panels)")


if __name__ == "__main__":
    main()
