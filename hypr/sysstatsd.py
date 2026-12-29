#!/usr/bin/env python3
"""System stats sampler for the Quickshell stats corner and panel.

Samples CPU, RAM, network and NVIDIA GPUs once a second and publishes, under
$XDG_RUNTIME_DIR/sysstats/:
  state.json                       full state + history, read by the Quickshell stats panel
  cpu.json mem.json net.json gpu.json   one JSON line each (the numbers in the bar)
Files are replaced atomically, so readers never see a partial write.

The graphs' interval and length come from sysstats.json next to this file (set from the stats
panel): each graph point is the average of `interval` one-second samples, or with mode "sample" the
last of them, or with "max" the highest. The samples are kept, so an edit, picked up within half a second, redraws the graphs
from them at once instead of starting over. Everything, the NVIDIA readings included, is sampled once a second and no more often.
"""
import json
import os
import subprocess
import threading
import time
from collections import deque

import psutil

CONFIG = os.path.expanduser("~/.config/hypr/sysstats.json")
DEFAULTS = {"interval": 1, "points": 600, "mode": "average"}
SAMPLE = 1      # seconds between samples
HISTORY = 36000  # samples kept: the longest window the panel offers (10s x 3600 points)
OUT = os.path.join(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"), "sysstats")


def load_config():
    cfg = dict(DEFAULTS)
    try:
        with open(CONFIG) as f:
            raw = json.load(f)
        cfg["interval"] = min(max(int(raw.get("interval", cfg["interval"])), 1), 60)
        cfg["points"] = min(max(int(raw.get("points", cfg["points"])), 10), 3600)
        if raw.get("mode") in ("average", "sample", "max"):
            cfg["mode"] = raw["mode"]
    except (OSError, ValueError, TypeError):
        pass
    return cfg


def config_mtime():
    try:
        return os.path.getmtime(CONFIG)
    except OSError:
        return 0


def fmt_bytes(n, rate=False, short=False):
    units = ("B", "K", "M", "G", "T") if short else ("B", "KiB", "MiB", "GiB", "TiB")
    for unit in units:
        if n < 1024 or unit == units[-1]:
            digits = 0 if unit == "B" else 1
            sep = "" if short else " "
            return f"{n:.{digits}f}{sep}{unit}" + ("/s" if rate else "")
        n /= 1024


class GpuReader(threading.Thread):
    """One persistent `nvidia-smi` looping at the sampling interval (no process spawn per tick)."""

    def __init__(self, interval):
        super().__init__(daemon=True)
        self.gpus = {}  # index -> dict(name, util, mem_used, mem_total)
        self.interval = interval
        self.proc = None

    def run(self):
        while True:
            try:
                self.proc = subprocess.Popen(
                    ["nvidia-smi", "--query-gpu=index,name,utilization.gpu,memory.used,memory.total",
                     "--format=csv,noheader,nounits", "-lms", str(round(self.interval * 1000))],
                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
            except OSError:
                return
            self.read(self.proc)
            self.proc.wait()
            if self.proc.returncode != 0:
                return

    def read(self, proc):
        for line in proc.stdout:
            parts = [p.strip() for p in line.split(",")]
            if len(parts) != 5:
                continue
            try:
                self.gpus[int(parts[0])] = {
                    "name": parts[1].replace("NVIDIA GeForce ", ""),
                    "util": float(parts[2]),
                    "mem_used": float(parts[3]) * 2**20,
                    "mem_total": float(parts[4]) * 2**20,
                }
            except ValueError:
                pass


def net_counters():
    rx = tx = 0
    for nic, c in psutil.net_io_counters(pernic=True).items():
        if nic != "lo":
            rx += c.bytes_recv
            tx += c.bytes_sent
    return rx, tx


def buckets(values, size, count, points, mode="average"):
    """The averages of `size` consecutive samples (or the last or highest of them, per `mode`), oldest
    first, at most `points` of them. They are aligned to the number of samples taken so far
    (`count`), so they don't shift as samples arrive; incomplete ones are left out. Rounded, to keep state.json small."""
    v = list(values)
    end = len(v) - count % size
    start = max(end - points * size, end % size)
    if mode == "sample":
        return [round(v[i + size - 1], 1) for i in range(start, end, size)]
    if mode == "max":
        return [round(max(v[i:i + size]), 1) for i in range(start, end, size)]
    return [round(sum(v[i:i + size]) / size, 1) for i in range(start, end, size)]


def publish(name, data):
    path = os.path.join(OUT, name)
    with open(path + ".tmp", "w") as f:
        json.dump(data, f, ensure_ascii=False)
        f.write("\n")
    os.replace(path + ".tmp", path)


def main():
    os.makedirs(OUT, exist_ok=True)
    cfg, cfg_time = load_config(), config_mtime()
    gpu = GpuReader(SAMPLE)
    gpu.start()
    keys = ("cpu", "mem_used", "mem_cached", "mem_free", "net_down", "net_up")
    hist = {k: deque(maxlen=HISTORY) for k in keys}
    gpu_hist = {}  # index -> {"util": deque, "mem": deque}
    count = 0      # samples taken so far
    psutil.cpu_percent(interval=None)
    prev, prev_t = net_counters(), time.monotonic()
    time.sleep(SAMPLE)

    def publish_state():   # the graphs: the samples averaged per the panel's settings
        avg = lambda v: buckets(v, cfg["interval"], count, cfg["points"], cfg["mode"])
        publish("state.json", {
            **{k: avg(v) for k, v in hist.items()},
            "freq": freq,
            "interval": cfg["interval"],
            "points": cfg["points"],
            "newest": count // cfg["interval"],   # the newest point's number, so one can be followed
            "mode": cfg["mode"],
            "mem_total": vm.total,
            "gpus": {str(i): {"name": g["name"], "mem_total": g["mem_total"],
                              "util": avg(gpu_hist[i]["util"]), "mem": avg(gpu_hist[i]["mem"])}
                     for i, g in gpus.items()},
        })

    while True:
        cpu = psutil.cpu_percent(interval=None)
        f = psutil.cpu_freq()
        freq = f.current if f else 0
        vm = psutil.virtual_memory()
        used, free = vm.total - vm.available, vm.free
        cached = max(vm.total - used - free, 0)
        now, cur = time.monotonic(), net_counters()
        down = max(cur[0] - prev[0], 0) / (now - prev_t)
        up = max(cur[1] - prev[1], 0) / (now - prev_t)
        prev, prev_t = cur, now

        for k, v in (("cpu", cpu), ("mem_used", used), ("mem_cached", cached),
                     ("mem_free", free), ("net_down", down), ("net_up", up)):
            hist[k].append(v)
        gpus = dict(gpu.gpus)
        for idx, g in gpus.items():
            h = gpu_hist.setdefault(idx, {"util": deque(maxlen=HISTORY),
                                          "mem": deque(maxlen=HISTORY)})
            h["util"].append(g["util"])
            h["mem"].append(g["mem_used"])
        count += 1
        if count % cfg["interval"] == 0:   # a new point on the graphs
            publish_state()

        # lines for the collapsed numbers in the Quickshell corner (the panel has the graphs)
        publish("cpu.json", {
            "text": f"󰻠 {cpu:.0f}%",
            "tooltip": f"CPU {cpu:.0f}% at {freq / 1000:.1f} GHz",
        })
        publish("mem.json", {
            "text": f"󰍛 {fmt_bytes(used, short=True)} used  {fmt_bytes(free, short=True)} free",
            "tooltip": (f"Used {fmt_bytes(used)}\nCached {fmt_bytes(cached)}\n"
                        f"Free {fmt_bytes(free)}\nTotal {fmt_bytes(vm.total)}"),
        })
        # totals are since boot (the kernel's interface counters, all interfaces but lo)
        publish("net.json", {
            "text": f"󰇚 {fmt_bytes(down, short=True)} ({fmt_bytes(cur[0], short=True)})"
                    f"  󰕒 {fmt_bytes(up, short=True)} ({fmt_bytes(cur[1], short=True)})",
            "tooltip": (f"Down {fmt_bytes(down, True)}\nUp {fmt_bytes(up, True)}\n"
                        f"Total since boot: down {fmt_bytes(cur[0])}, up {fmt_bytes(cur[1])}"),
        })
        if gpus:
            parts = [f"{g['name'].replace('RTX ', '')} {g['util']:.0f}% {fmt_bytes(g['mem_used'], short=True)}"
                     for _, g in sorted(gpus.items())]
            publish("gpu.json", {
                "text": "󰢮 " + "  ".join(parts),
                "tooltip": "\n".join(
                    f"{g['name']}: {g['util']:.0f}% usage, "
                    f"{fmt_bytes(g['mem_used'])} / {fmt_bytes(g['mem_total'])}"
                    for _, g in sorted(gpus.items())),
            })
        # wait for the next sample, checking twice a second whether the settings changed: if so,
        # redraw the graphs from the samples kept
        deadline = time.monotonic() + SAMPLE
        while (left := deadline - time.monotonic()) > 0:
            time.sleep(min(0.5, left))
            if config_mtime() != cfg_time:
                cfg, cfg_time = load_config(), config_mtime()
                publish_state()


if __name__ == "__main__":
    main()
