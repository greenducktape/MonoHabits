"""Fills an account with a realistic year of habits (screenshots / App Review demo).

usage: python3 seed_demo.py [server] [email] [password]
default: local dev server, demo@example.com. Only ever resets the account it logs into.
"""
import datetime, json, random, sys, urllib.request

B = sys.argv[1] if len(sys.argv) > 1 else "http://localhost:3000"
random.seed(7)


def call(m, p, b=None, t=None):
    r = urllib.request.Request(B + p, method=m, data=json.dumps(b).encode() if b is not None else None)
    r.add_header("Content-Type", "application/json")
    if t:
        r.add_header("Authorization", "Bearer " + t)
    try:
        with urllib.request.urlopen(r) as x:
            return json.loads(x.read() or b"null")
    except urllib.error.HTTPError as e:
        return json.loads(e.read() or b"null")


EMAIL = sys.argv[2] if len(sys.argv) > 2 else "demo@example.com"
PW = sys.argv[3] if len(sys.argv) > 3 else "demodemo1"
res = call("POST", "/api/auth/register", {"email": EMAIL, "password": PW, "client": "ios"})
if not res.get("token"):
    res = call("POST", "/api/auth/login", {"email": EMAIL, "password": PW, "client": "ios"})
T = res["token"]
call("POST", "/api/reset", None, T)

# title, weekly days (None = daily), base success probability
HABITS = [
    ("Read 20 pages", None, 0.82),
    ("Workout", [1, 3, 5], 0.86),
    ("Pray", None, 0.93),
    ("No phone in bed", None, 0.62),
    ("10k steps", None, 0.71),
    ("Journal", None, 0.55),
    ("Long run", [7], 0.8),
]
today = datetime.date.today()
start = today - datetime.timedelta(days=360)
rows = []
d = start
while d < today:
    month_boost = ((d - start).days // 30) * 0.012  # gets better over the year
    for title, days, p in HABITS:
        if days and d.isoweekday() not in days:
            continue
        r = random.random()
        prob = min(p + month_boost, 0.97)
        if r < prob:
            rows.append({"date": d.isoformat(), "title": title, "status": "completed", "completed": True})
        elif r < prob + 0.06:
            rows.append({"date": d.isoformat(), "title": title, "status": "skipped", "completed": False})
    d += datetime.timedelta(days=1)

# Small chunks: older servers cap JSON bodies at 100 kB.
for i in range(0, len(rows), 400):
    r = call("POST", "/api/import", {"data": rows[i:i + 400]}, T)
    assert r and r.get("success"), r

habits = call("GET", f"/api/habits?date={today}&include_inactive=1", None, T)
by_title = {h["title"]: h for h in habits}
for title, days, _ in HABITS:
    h = by_title[title]
    freq = "daily" if not days else "weekly:" + ",".join(map(str, days))
    call("PUT", f"/api/habits/{h['id']}", {"title": title, "frequency": freq}, T)

order = [by_title[t]["id"] for t, _, _ in HABITS]
call("PUT", "/api/habits/order", {"ids": order}, T)

# Today: some done
for t in ["Read 20 pages", "Pray", "10k steps"]:
    call("POST", f"/api/habits/{by_title[t]['id']}/toggle", {"date": today.isoformat()}, T)

for title, status in [("Run a half marathon", "completed"), ("Read 24 books", "completed"),
                      ("30 days no sugar", "completed"), ("Morning routine for 100 days", "completed"),
                      ("Run a marathon", "active"), ("Learn Hebrew basics", "locked")]:
    call("POST", "/api/milestones", {"title": title, "x": 0, "y": 0, "status": status}, T)

print("rows", len(rows), "habits", [(h["id"], h["title"]) for h in habits])
