#!/usr/bin/env python3
"""Resumable, rate-limited fetch of pt captions (json3) for Fundamentos edited videos + lives.
Usage: FUND_DATA_DIR=<dir> python3 scripts/fundamentos/fetch_transcripts.py   (re-run any time; skips videos already done)
Output: transcripts/<videoId>.<lang>.json3 ; status in transcripts/_status.json
"""
import json, os, random, subprocess, sys, time
# Data dir (catalog.json, .venv with yt-dlp, transcripts/). Default: /workspace/ka25-fundamentos on the box.
ROOT = os.environ.get("FUND_DATA_DIR", "/workspace/ka25-fundamentos")
YT = os.path.join(ROOT, ".venv/bin/yt-dlp")
OUT = os.path.join(ROOT, "transcripts")
STATUS = os.path.join(OUT, "_status.json")
os.makedirs(OUT, exist_ok=True)
cat = json.load(open(os.path.join(ROOT, "data/catalog.json")))
queue = [v for v in cat["videos"] if v["kind"] in ("edited", "live")]
# edited first (shorter, cover every lesson), then lives
queue.sort(key=lambda v: (0 if v["kind"] == "edited" else 1, -(v["lesson"] if isinstance(v["lesson"], int) else 0)))
status = json.load(open(STATUS)) if os.path.exists(STATUS) else {}
def save():
    tmp = STATUS + ".tmp"; json.dump(status, open(tmp, "w"), indent=1); os.replace(tmp, STATUS)
def have(vid):
    return any(f.startswith(vid + ".") and f.endswith(".json3") for f in os.listdir(OUT))
backoff = 600
for i, v in enumerate(queue):
    vid = v["id"]
    if have(vid) or status.get(vid, {}).get("state") in ("done", "no_captions"):
        continue
    if status.get(vid, {}).get("tries", 0) >= 4:
        continue
    cmd = [YT, "--skip-download", "--write-subs", "--write-auto-subs", "--sub-langs", "pt-BR,pt-orig,pt",
           "--sub-format", "json3", "--extractor-args", "youtube:lang=pt", "--sleep-subtitles", "5",
           "-o", os.path.join(OUT, "%(id)s.%(ext)s"), f"https://www.youtube.com/watch?v={vid}"]
    r = subprocess.run(cmd, capture_output=True, text=True)
    err = (r.stderr or "")[-400:]
    st = status.setdefault(vid, {"tries": 0}); st["tries"] += 1; st["kind"] = v["kind"]; st["lesson"] = v["lesson"]
    if have(vid):
        st["state"] = "done"; print(f"[{i+1}/{len(queue)}] ok {vid} L{v['lesson']} {v['kind']}", flush=True); backoff = 600
    elif "429" in err or "bot" in err or "Sign in" in err:
        st["state"] = "rate_limited"; save()
        print(f"[{i+1}/{len(queue)}] rate-limited on {vid}; sleeping {backoff}s", flush=True)
        time.sleep(backoff); backoff = min(backoff * 2, 3600)
        continue
    elif "no subtitles" in (r.stdout + err).lower() or "There are no subtitles" in err:
        st["state"] = "no_captions"; print(f"[{i+1}/{len(queue)}] no captions {vid}", flush=True)
    else:
        st["state"] = "error"; st["err"] = err; print(f"[{i+1}/{len(queue)}] error {vid}: {err[-160:]}", flush=True)
    save()
    time.sleep(random.uniform(25, 45))
done = sum(1 for v in queue if have(v["id"]))
print(f"FINISHED pass: {done}/{len(queue)} videos have transcripts", flush=True)
