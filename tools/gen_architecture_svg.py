#!/usr/bin/env python3
"""Generate docs/architecture.svg (the README diagram).

Plain SVG with generic line icons and product names as labels, so it renders crisply on GitHub
in light and dark mode (it draws its own white background). Edit the layout below and re-run:
    python3 tools/gen_architecture_svg.py
"""

import pathlib
from xml.sax.saxutils import escape

OUT = pathlib.Path(__file__).resolve().parents[1] / "docs" / "architecture.svg"
W, H = 1400, 1012
FONT = "Inter, -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif"

INK, MUTED, LINE = "#202124", "#5F6368", "#DADCE0"
CAT = {  # (icon background, icon stroke)
    "ext": ("#F1F3F4", "#5F6368"),
    "req": ("#E8F0FE", "#1A73E8"),
    "gpu": ("#E6F4EA", "#188038"),
    "store": ("#E4F7FB", "#007B83"),
    "obs": ("#FEF3E0", "#E37400"),
    "scale": ("#F3E8FD", "#9334E6"),
    "sec": ("#E8EAF6", "#3949AB"),
}
FLOW = {
    "req": ("#1A73E8", 2.6, None),
    "weights": ("#188038", 2.2, None),
    "image": ("#80868B", 1.8, "6 5"),
    "metrics": ("#E37400", 2.0, "6 4"),
    "scale": ("#9334E6", 2.2, None),
}

# 24x24 line icons (original, generic shapes)
ICONS = {
    "laptop": '<rect x="4" y="5" width="16" height="11" rx="1.5"/><path d="M2 19h20"/>',
    "cube": '<path d="M12 3l8 4.5v9L12 21l-8-4.5v-9z"/><path d="M4 7.5l8 4.5 8-4.5M12 12v9"/>',
    "key": '<circle cx="8" cy="12" r="4"/><path d="M12 12h9M18 12v3M21 12v2"/>',
    "bucket": '<ellipse cx="12" cy="6" rx="8" ry="2.5"/>'
              '<path d="M4 6l1.8 12.3c.3 1.4 3 2.7 6.2 2.7s5.9-1.3 6.2-2.7L20 6"/>',
    "layers": '<rect x="4" y="3.5" width="16" height="5" rx="1"/><rect x="4" y="10" width="16" height="5" rx="1"/>'
              '<rect x="4" y="16.5" width="16" height="5" rx="1"/>',
    "download": '<path d="M12 3v11M7.5 9.5L12 14l4.5-4.5"/><path d="M4 16v4h16v-4"/>',
    "gateway": '<circle cx="11" cy="12" r="2.6"/><path d="M2.5 12h5.9M13.2 10.5L20 5.5M13.2 13.5L20 18.5"/>'
               '<path d="M16.5 5.2H20v3.5M16.5 18.8H20v-3.5"/>',
    "bolt": '<path d="M13 2.5L5.5 13.5h5.8l-1 8 7.7-11h-5.8z"/>',
    "gauge": '<path d="M3.5 17a8.5 8.5 0 1 1 17 0"/><path d="M12 17l4.2-5.2"/><circle cx="12" cy="17" r="1.2"/>'
             '<path d="M6.5 12.5l1 .7M17.5 12.5l-1 .7M12 8.5v1.3"/>',
    "scale": '<rect x="2.5" y="7" width="8" height="10" rx="1.5"/>'
             '<rect x="13.5" y="7" width="8" height="10" rx="1.5" stroke-dasharray="2 2"/><path d="M17.5 10v4M15.5 12h4"/>',
    "tsdb": '<ellipse cx="12" cy="5" rx="8" ry="2.5"/><path d="M4 5v14c0 1.4 3.6 2.5 8 2.5s8-1.1 8-2.5V5"/>'
            '<path d="M7.5 15.5l3-3.2 2.8 2 3.4-4.3"/>',
    "dashboard": '<rect x="3" y="4" width="18" height="16" rx="2"/><path d="M3 8.5h18M7.5 17v-3.5M11.5 17v-6M15.5 17v-4.5"/>',
    "chip": '<rect x="6" y="6" width="12" height="12" rx="1.5"/><rect x="9.5" y="9.5" width="5" height="5" rx=".5"/>'
            '<path d="M9 3v3M12 3v3M15 3v3M9 18v3M12 18v3M15 18v3M3 9h3M3 12h3M3 15h3M18 9h3M18 12h3M18 15h3"/>',
    "nodes": '<rect x="3" y="4" width="14" height="6" rx="1"/><rect x="3" y="13" width="14" height="6" rx="1"/>'
             '<path d="M6 7h.01M6 16h.01M20.5 13v6M17.5 16h6"/>',
    "cloud": '<path d="M7 18.5h10.5a4 4 0 0 0 .3-8 6 6 0 0 0-11.6 1A3.6 3.6 0 0 0 7 18.5z"/>',
    "cluster": '<circle cx="12" cy="5" r="2.4"/><circle cx="5" cy="18" r="2.4"/><circle cx="19" cy="18" r="2.4"/>'
               '<path d="M10.8 7.2L6.2 15.8M13.2 7.2l4.6 8.6M7.4 18h9.2"/>',
    "server": '<rect x="4" y="4" width="16" height="7" rx="1.2"/><rect x="4" y="13" width="16" height="7" rx="1.2"/>'
              '<path d="M7.5 7.5h.01M7.5 16.5h.01"/>',
}

out: list[str] = []


def add(s: str) -> None:
    out.append(s)


def text(x, y, s, size=12.0, weight=400, fill=INK, anchor="start", extra=""):
    add(f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}" '
        f'text-anchor="{anchor}" {extra}>{escape(s)}</text>')


def glyph(name, x, y, size, color, sw=1.8):
    k = size / 24
    add(f'<g transform="translate({x} {y}) scale({k:.4f})" fill="none" stroke="{color}" '
        f'stroke-width="{sw / k:.2f}" stroke-linecap="round" stroke-linejoin="round">{ICONS[name]}</g>')


def icon(name, cx, cy, cat, r=18):
    bg, fg = CAT[cat]
    add(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="{bg}"/>')
    glyph(name, cx - 11, cy - 11, 22, fg)


def card(x, y, w, h, cat, ico, title, lines=(), opacity=1.0, dashed=False):
    dash = ' stroke-dasharray="5 4"' if dashed else ""
    add(f'<g opacity="{opacity}">')
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="#FFFFFF" stroke="{LINE}"{dash} '
        f'filter="url(#shadow)"/>')
    add(f'<rect x="{x}" y="{y + 10}" width="3.5" height="{h - 20}" rx="1.75" fill="{CAT[cat][1]}"/>')
    block = 18 + 15 * len(lines)
    top = y + (h - block) / 2
    icon(ico, x + 30, y + h / 2, cat)
    text(x + 58, top + 13.5, title, 14.5, 600)
    for i, line in enumerate(lines):
        text(x + 58, top + 31 + 15 * i, line, 11.5, 400, MUTED)
    add("</g>")


def zone(x, y, w, h, fill, stroke, label, sub="", ico=None, color=INK, dashed=False, rx=14, size=13):
    dash = ' stroke-dasharray="6 5"' if dashed else ""
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" stroke="{stroke}"'
        f' stroke-width="1.2"{dash}/>')
    tx = x + 16
    if ico:
        glyph(ico, x + 14, y + 9, 18, color, 1.7)
        tx = x + 40
    add(f'<text x="{tx}" y="{y + 23}" font-size="{size}" font-weight="600" fill="{color}">{escape(label)}'
        + (f'<tspan font-weight="400" fill="{MUTED}">  {escape(sub)}</tspan>' if sub else "") + "</text>")


def ns(x, y, w, h, name):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="none" stroke="#C4C7C5" '
        f'stroke-width="1" stroke-dasharray="3 4"/>')
    text(x + 12, y + 17, f"namespace {name}", 10.5, 500, MUTED)


def arrow(points, flow):
    color, width, dash = FLOW[flow]
    d = "M" + " L".join(f"{px} {py}" for px, py in points)
    dash_attr = f' stroke-dasharray="{dash}"' if dash else ""
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{width}" stroke-linejoin="round"'
        f'{dash_attr} marker-end="url(#arrow-{flow})"/>')


def dot(x, y, flow):
    add(f'<circle cx="{x}" cy="{y}" r="3.6" fill="{FLOW[flow][0]}"/>')


def badge(cx, cy, n, flow="scale"):
    add(f'<circle cx="{cx}" cy="{cy}" r="10.5" fill="{FLOW[flow][0]}" stroke="#FFFFFF" stroke-width="2"/>')
    text(cx, cy + 4.2, str(n), 11.5, 700, "#FFFFFF", "middle")


def flow_label(x, y, s, flow, anchor="start"):
    text(x, y, s, 11, 600, FLOW[flow][0], anchor)


def build() -> str:
    # ---------------------------------------------------------------- header
    text(40, 50, "vLLM on Spot L4 GPUs behind LiteLLM, autoscaled by KEDA on vLLM metrics", 22, 700)
    text(40, 75, "Kubernetes on Google Cloud (GKE)  ·  Terraform for infrastructure  ·  Helm for everything in the cluster",
         13, 400, MUTED)

    # ---------------------------------------------------------------- outside GCP
    card(24, 250, 220, 80, "ext", "cube", "Hugging Face Hub", ["open weights", "Qwen3.5-9B safetensors"])
    card(24, 410, 220, 96, "ext", "laptop", "Clients & you", ["apps and agents", "make smoke / load / ui", "kubectl port-forward"])

    # ---------------------------------------------------------------- GCP project
    zone(266, 100, 1110, 805, "#F8F9FA", LINE, "Google Cloud project", "us-central1", "cloud", INK, size=14)
    card(300, 140, 250, 82, "sec", "key", "Workload Identity", ["pods read/write GCS", "no service account keys"])
    card(580, 140, 260, 82, "store", "bucket", "Cloud Storage", ["models bucket", "weights + _SUCCESS marker"])
    card(1020, 140, 280, 82, "store", "layers", "Artifact Registry", ["Docker Hub pull-through cache", "vLLM image, in-region"])

    # ---------------------------------------------------------------- GKE
    zone(286, 245, 1070, 640, "#F3F7FE", "#AECBFA", "GKE Standard cluster",
         "zonal · Workload Identity · Image streaming", "cluster", "#174EA6")

    # CPU pool
    zone(306, 285, 470, 580, "#FFFFFF", LINE, "cpu-pool", "Spot e2-standard-4 · platform", "server", INK, rx=12)
    ns(322, 322, 438, 248, "llm")
    card(338, 348, 406, 62, "ext", "download", "model-download Job", ["Hugging Face → GCS, once per model revision"])
    card(338, 422, 406, 74, "req", "gateway", "LiteLLM gateway", ["OpenAI-compatible API :4000", "retries · cooldowns · /metrics"])
    card(338, 508, 212, 52, "ext", "bolt", "loadgen Job", ["staged concurrent streams"])
    ns(322, 590, 218, 259, "keda")
    card(338, 620, 186, 86, "scale", "gauge", "KEDA", ["ScaledObject: vllm", "3 triggers on vLLM"])
    card(338, 748, 186, 86, "scale", "scale", "HPA", ["keda-hpa-vllm", "vLLM replicas 0 → 2"])
    ns(552, 590, 208, 259, "monitoring")
    card(568, 620, 176, 86, "obs", "tsdb", "Prometheus", ["scrapes every 15 s", "alert rules"])
    card(568, 748, 176, 86, "obs", "dashboard", "Grafana", ["vLLM & LiteLLM", "dashboards"])

    # GPU pool
    zone(806, 285, 530, 580, "#FFFFFF", "#81C995", "gpu-spot-l4",
         "Spot g2-standard-8 · NVIDIA L4 24 GB · 0–2 nodes", "chip", "#137333", rx=12)
    add('<rect x="822" y="324" width="498" height="164" rx="10" fill="#F6FBF7" stroke="#A8DAB5" stroke-dasharray="5 4"/>')
    text(836, 342, "node 1", 10.5, 600, "#137333")
    card(838, 354, 466, 120, "gpu", "chip", "vLLM", [
        "Qwen3.5-9B · FP8 on the fly · max_num_seqs 16",
        "weights streamed from GCS (Run:ai streamer)",
        "OpenAI API :8000 · /metrics",
    ])
    add('<rect x="822" y="504" width="498" height="164" rx="10" fill="#FBFDFB" stroke="#CEEAD6" stroke-dasharray="5 4"/>')
    text(836, 522, "node 2 · added under load, removed when idle", 10.5, 600, "#5E9E6E")
    card(838, 534, 466, 120, "gpu", "chip", "vLLM replica 2", [
        "same pod spec, cold-starts on a new Spot node",
        "joins the vllm Service → LiteLLM spreads load",
    ], opacity=0.82, dashed=True)
    card(822, 712, 498, 104, "scale", "nodes", "GKE cluster autoscaler", [
        "Pending vLLM pod → add a Spot L4 node (any gpu_zone)",
        "empty node → remove it (OPTIMIZE_UTILIZATION)",
    ])

    # ---------------------------------------------------------------- flows
    # model weights
    arrow([(244, 290), (276, 290), (276, 379), (336, 379)], "weights")
    arrow([(744, 366), (791, 366), (791, 224)], "weights")
    arrow([(840, 172), (990, 172), (990, 236), (1255, 236), (1255, 352)], "weights")
    flow_label(1247, 270, "weights stream at start", "weights", anchor="end")
    # image
    arrow([(1290, 222), (1290, 352)], "image")
    flow_label(1297, 270, "image", "image")
    # requests
    arrow([(244, 458), (336, 458)], "req")
    arrow([(744, 459), (797, 459), (797, 414), (836, 414)], "req")
    arrow([(797, 459), (797, 594), (836, 594)], "req")
    dot(797, 459, "req")
    # metrics
    arrow([(838, 632), (784, 632), (784, 663), (746, 663)], "metrics")
    arrow([(715, 496), (715, 618)], "metrics")
    arrow([(656, 706), (656, 746)], "metrics")
    arrow([(568, 663), (526, 663)], "metrics")
    # scaling control
    arrow([(431, 706), (431, 746)], "scale")
    arrow([(431, 834), (431, 875), (1346, 875), (1346, 594), (1306, 594)], "scale")
    arrow([(1071, 712), (1071, 670)], "scale")
    badge(784, 648, 1, "metrics")
    badge(546, 663, 2, "metrics")
    badge(1346, 740, 3)
    badge(1071, 691, 4)

    # ---------------------------------------------------------------- legend
    lx, ly = 40, 940
    for label, flow in (("Request path", "req"), ("Model weights", "weights"), ("Container image", "image"),
                        ("Metrics", "metrics"), ("Scaling control", "scale")):
        color, width, dash = FLOW[flow]
        dash_attr = f' stroke-dasharray="{dash}"' if dash else ""
        add(f'<path d="M{lx} {ly} H{lx + 34}" stroke="{color}" stroke-width="{width}"{dash_attr} '
            f'marker-end="url(#arrow-{flow})"/>')
        text(lx + 44, ly + 4.5, label, 12.5, 500, INK)
        lx += 44 + len(label) * 7.6 + 34
    text(40, 978, "Scale-up:  ① vLLM exports queue depth and KV-cache usage  →  ② KEDA queries Prometheus  →  "
         "③ HPA raises vLLM replicas  →  ④ the Pending pod makes the autoscaler add a Spot L4 node", 12.5, 400, MUTED)

    defs = ['<defs>',
            '<filter id="shadow" x="-10%" y="-10%" width="120%" height="130%">'
            '<feDropShadow dx="0" dy="1" stdDeviation="1.3" flood-color="#3C4043" flood-opacity="0.12"/></filter>']
    for flow, (color, _, _) in FLOW.items():
        defs.append(f'<marker id="arrow-{flow}" viewBox="0 0 10 10" refX="8.5" refY="5" markerWidth="7" '
                    f'markerHeight="7" orient="auto-start-reverse"><path d="M1 1.2L9 5L1 8.8z" fill="{color}"/></marker>')
    defs.append("</defs>")

    return "\n".join([
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" '
        f'font-family="{FONT}" role="img" aria-labelledby="t d">',
        '<title id="t">Architecture: vLLM on Spot L4 GPUs behind LiteLLM, autoscaled by KEDA</title>',
        '<desc id="d">Clients call LiteLLM in a GKE CPU node pool, which routes to vLLM replicas on Spot L4 GPU '
        'nodes. A Job copies weights from Hugging Face to Cloud Storage; vLLM streams them at start. Prometheus '
        'scrapes vLLM and LiteLLM; KEDA reads queue depth and KV-cache usage and drives the HPA; the cluster '
        'autoscaler adds and removes Spot L4 nodes.</desc>',
        *defs,
        f'<rect width="{W}" height="{H}" rx="18" fill="#FFFFFF"/>',
        *out,
        "</svg>",
    ])


if __name__ == "__main__":
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(build() + "\n")
    print(f"wrote {OUT}")
