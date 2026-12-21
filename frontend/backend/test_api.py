"""Smoke test for the Analytics API against a running server (Step 12).

    python test_api.py                       # http://localhost:8000
    API_URL=http://host:8000 python test_api.py

WARNING: it reloads, then removes, the demo data. Your live rows are kept
(it adds two live test rows dated 2000-01-01 and deletes them at the end).
Standard library only, so it runs with any Python 3.
"""
import json
import os
import sys
import urllib.error
import urllib.request

BASE = os.environ.get("API_URL", "http://localhost:8000").rstrip("/") + "/api"
TEST_DAY = "2000-01-01"
failures = 0


def call(method, path, body=None, expect=200):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            status, text = r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        status, text = e.code, e.read().decode()
    check(f"{method} {path} -> {expect}", status == expect, f"got {status}: {text[:200]}")
    return json.loads(text) if text else None


def check(name, ok, detail=""):
    global failures
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f"  ({detail})"))
    if not ok:
        failures += 1


h = call("GET", "/health")
check("health ok", h and h["ok"] is True)

seeded = call("POST", "/admin/seed-demo")
check("demo seeded", seeded["inserted"] > 0, seeded)
h = call("GET", "/health")
check("health sees demo", h["has_demo"] and h["total_activities"] >= seeded["inserted"])
day = h["latest_date"]

people = call("GET", f"/people/by-date?date={day}")
check("people count > 0", people["count"] > 0, people)

stats = call("GET", f"/activities/by-date?date={day}")
check("3 labels in order", [s["activity_type"] for s in stats] == ["Walking", "Running", "Staying"])

vids = call("GET", "/videos")
check("videos listed", len(vids) > 0)
by_video = call("GET", f"/activities/by-video?video_id={vids[0]['video_id']}")
check("by-video sums to video count",
      sum(s["count"] for s in by_video) == vids[0]["activity_count"])

page = call("GET", "/activities/all?limit=5&offset=0")
check("page of 5", len(page["items"]) == 5 and page["total"] >= 5, page["total"])
page2 = call("GET", "/activities/all?limit=5&offset=5")
check("pages differ", {i["activity_id"] for i in page["items"]}.isdisjoint(
    {i["activity_id"] for i in page2["items"]}))
staying = call("GET", "/activities/all?activity=Staying&limit=500")
check("activity filter", all(i["activity_type"] == "Staying" for i in staying["items"]))
search = call("GET", "/activities/all?search=library&limit=500")
check("search filter", all("library" in (i["building_name"] + i["video_name"]).lower()
                           for i in search["items"]))
call("GET", "/activities/all?activity=Flying", expect=422)

mx = call("GET", "/activities/max-day")
check("max day", mx["count"] > 0 and mx["date"] is not None, mx)

# live episodes: same visit (tracker) -> one person
a = call("POST", "/activities/live", {"activity_type": "Walking", "activity_date": TEST_DAY,
                                      "start_time_sec": 100, "end_time_sec": 108,
                                      "tracker_id": 946684900}, expect=201)
b = call("POST", "/activities/live", {"activity_type": "Staying", "activity_date": TEST_DAY,
                                      "start_time_sec": 108, "end_time_sec": 117.5,
                                      "alerted": True, "tracker_id": 946684900}, expect=201)
check("same visit, same person", a["person_id"] == b["person_id"])
call("POST", "/activities/live", {"activity_type": "Sitting", "activity_date": TEST_DAY,
                                  "start_time_sec": 1, "end_time_sec": 2, "tracker_id": 1},
     expect=422)
call("POST", "/activities/live", {"activity_type": "Walking", "activity_date": TEST_DAY,
                                  "start_time_sec": 9, "end_time_sec": 2, "tracker_id": 1},
     expect=422)
live = call("GET", f"/activities/all?date={TEST_DAY}")
check("live rows stored", live["total"] == 2 and any(
    i["alerted"] and abs(i["duration_sec"] - 9.5) < 1e-6 for i in live["items"]), live)
check("live source", all(i["source"] == "live" and i["video_name"] == f"live_{TEST_DAY}"
                         for i in live["items"]))
call("GET", f"/people/by-date?date={TEST_DAY}")

removed = call("DELETE", "/admin/demo")
check("demo removed", removed["removed_videos"] > 0)
h = call("GET", "/health")
check("health: no demo, live kept", not h["has_demo"] and h["has_live"])
gone = call("DELETE", f"/activities/live?date={TEST_DAY}")
check("test live rows removed", gone["removed_videos"] == 1)

print()
print("ALL PASSED" if failures == 0 else f"{failures} FAILED")
sys.exit(1 if failures else 0)
