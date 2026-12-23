#!/usr/bin/env python3
"""G3.1: several headless bot clients against one server, all separate OS processes on
loopback (tests/net_bot_cli.gd). Each round is a fresh disposable world, a seeded mix of
play and abuse, and server crashes (kill -9) or graceful restarts in the middle.

Four bots are four PLAYERS (own key -> own pack, axe claim, position, request ids) racing
for one shared oak of 4 units. A fifth bot, the thief, uses bot0's key: that makes it the
same player (dev identity, not security), never at the same time as bot0.

Rounds with "net=bad" go through a UDP relay on loopback that delays, reorders, duplicates
and loses packets: SIMULATED network conditions, not a real bad network.
Usage: tests/net_multi.py <godot> [rounds] [first seed]
"""
import glob, hashlib, json, os, random, re, select, shutil, signal, socket, subprocess, sys, tempfile, threading, time
GODOT = sys.argv[1]; ROUNDS = int(sys.argv[2]) if len(sys.argv) > 2 else 10; SEED = int(sys.argv[3]) if len(sys.argv) > 3 else 1
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PLAYERS = 4; BOTS = 5; SECONDS = 20; failed = False
ENV = dict(os.environ)

def check(ok, text):
    global failed
    failed |= not ok
    print(("  PASS " if ok else "  FAIL ") + text, flush=True)

class Relay(threading.Thread):
    """client <-> relay <-> server, one upstream socket per client address."""
    def __init__(self, port, server_port, seed):
        super().__init__(daemon=True); self.rng = random.Random(seed); self.sp = server_port; self.stop = False
        self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); self.s.bind(("127.0.0.1", port))
        self.up = {}; self.q = []; self.lost = self.dup = self.sent = 0
    def push(self, sock, data, to):
        self.sent += 1
        if self.rng.random() < 0.05: self.lost += 1; return
        twice = self.rng.random() < 0.03; self.dup += twice
        for _ in range(1 + twice):
            self.q.append((time.time() + self.rng.uniform(0.005, 0.09), sock, data, to))
    def run(self):
        while not self.stop:
            r, _, _ = select.select([self.s] + list(self.up.values()), [], [], 0.004)
            for k in r:
                try: data, a = k.recvfrom(65535)
                except OSError: continue
                if k is self.s:
                    if a not in self.up:
                        u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); u.bind(("127.0.0.1", 0)); self.up[a] = u
                    self.push(self.up[a], data, ("127.0.0.1", self.sp))
                else:
                    self.push(self.s, data, next(c for c, u in self.up.items() if u is k))
            now = time.time()
            for item in [i for i in self.q if i[0] <= now]:
                self.q.remove(item)
                try: item[1].sendto(item[2], item[3])
                except OSError: pass

def server(world, port, log):
    p = subprocess.Popen([GODOT, "--headless", "--path", ROOT, "--", "--server", "--world", world, "--port", str(port)],
                         stdout=open(log, "a"), stderr=subprocess.STDOUT, env=ENV)
    want = open(log).read().count("[server] ready") + 1; t = time.time()
    while open(log).read().count("[server] ready") < want:
        if p.poll() is not None or time.time() - t > 20: return None
        time.sleep(0.05)
    return p

def pid(name):
    h = lambda t: hashlib.sha256(t.encode()).hexdigest()[:32]
    return "k" + h("aftermath-player:" + h("nettest:" + name))

def files(world):
    w = json.load(open(world + "/world.json")); node = w.get("resources", {}).get("oak_1", {"remaining": 4}); out = {}
    for f in glob.glob(world + "/player_k*.json"):
        p = json.load(open(f)); count = lambda item: sum(int(s["quantity"]) for s in p["inventory"] if s["item_id"] == item)
        out[p["player_id"]] = {"wood": count("wood"), "axe": count("axe_basic"), "claim": p.get("claims", {}).get("starter_axe") is True,
                               "other": [s for s in p["inventory"] if s["item_id"] not in ("wood", "axe_basic")]}
    return out, int(node["remaining"])

def round_(i, seed, tmp):
    rng = random.Random(seed); bad_net = i % 2 == 1; port = 30000 + rng.randrange(2000) * 2
    world = f"{tmp}/w{i}"; log = f"{tmp}/s{i}.log"; open(log, "w").close()
    srv = server(world, port, log); t0 = time.time()
    if srv is None: check(False, f"round {i}: server did not start"); return None
    relay = None; bport = port
    if bad_net: bport = port + 1; relay = Relay(bport, port, seed); relay.start()
    bots = [subprocess.Popen([GODOT, "--headless", "--path", ROOT, "-s", "res://tests/net_bot_cli.gd", "--", str(bport), f"bot{b}", str(seed * 10 + b), str(SECONDS)] + (["bot0"] if b == PLAYERS else []),
            stdout=open(f"{tmp}/b{i}_{b}.txt", "w"), stderr=subprocess.STDOUT, env=ENV) for b in range(BOTS)]
    kills = stops = 0; codes = []
    for at in sorted(rng.uniform(3, SECONDS - 4) for _ in range(2)):
        time.sleep(max(0, t0 + at - time.time()))
        if rng.random() < 0.5: srv.send_signal(signal.SIGKILL); srv.wait(); kills += 1
        else: os.mkdir(world + ".stop"); codes.append(srv.wait(20)); stops += 1
        srv = server(world, port, log)
        if srv is None: check(False, f"round {i}: server did not restart: {open(log).read()[-300:]}"); [b.kill() for b in bots]; return None
    for b in bots: b.wait(SECONDS + 30)
    os.mkdir(world + ".stop"); codes.append(srv.wait(20))
    if relay: relay.stop = True
    slog = open(log).read(); ev = []; bot_err = 0
    for b in range(BOTS):
        txt = open(f"{tmp}/b{i}_{b}.txt").read(); bot_err += txt.count("SCRIPT ERROR")
        ev += [json.loads(l[4:]) for l in txt.splitlines() if l.startswith("BOT ")]
    ev.sort(key=lambda e: e["ms"])
    d, left = files(world); res = [e for e in ev if e["t"] == "result"]; good = [e for e in res if e["ok"]]
    problems = []
    def need(c, t):
        if not c: problems.append(t)
    names = {pid(f"bot{b}"): f"bot{b}" for b in range(PLAYERS)}
    need(set(d) <= set(names), f"unknown player files {set(d) - set(names)}")
    total = sum(p["wood"] for p in d.values())
    need(total == 2 * (4 - left), f"{total} wood in all packs does not match the oak ({left} left): duplicated or lost")
    done = len(re.findall(r"\[server\] harvest by \S+: ok=true", slog))
    need(done <= total // 2 <= done + kills, f"{done} harvests executed but {total} wood on disk (kills={kills})")
    need(all(p["axe"] <= 1 and p["claim"] == (p["axe"] == 1) and not p["other"] for p in d.values()), f"axes/claims: {d}")
    need(not any(e["ok"] and e["kind"] not in ("harvest", "take_tool") for e in res), "a forbidden action succeeded")
    need(not any(e["reason"] == "WrongSession" for e in res), "a joined player was told WrongSession")
    by = {}
    for e in good: by.setdefault((e["who"], e["kind"], e["rid"]), []).append(e)
    for k, v in by.items(): need(len({(e["remaining"], e["quantity"]) for e in v}) == 1, f"request {k} got different answers: {v}")
    units = [int(v[0]["remaining"]) for k, v in by.items() if k[1] == "harvest"]
    need(len(units) == len(set(units)), f"two requests both took the same unit of the shared tree: {sorted(units)}")
    for p, name in names.items():
        mine = d.get(p, {"wood": 0, "axe": 0}); wel = sorted((e for e in ev if e["t"] == "welcome" and e["who"] == name), key=lambda e: e["epoch"])
        need(sum(k[0] == name and k[1] == "harvest" for k in by) <= mine["wood"] // 2, f"{name}: more harvests confirmed than wood on disk")
        need(len({e["epoch"] for e in wel}) == len(wel), f"{name}: a request-id epoch was issued twice")
        for f, up in (("wood", 1), ("axe", 1), ("left", -1)):
            s = [e[f] * up for e in wel]; need(s == sorted(s), f"{name}: {f} went backwards between welcomes: {s}")
        need(not wel or wel[-1]["wood"] <= mine["wood"], f"{name}: the last welcome showed more wood than the file has")
    need(all(c == 0 for c in codes), f"server exit codes {codes}")
    need("SCRIPT ERROR" not in slog and bot_err == 0, "script errors")
    need(not os.path.exists(world + "/world.lock") and not os.path.exists(world + ".stop"), "lock or stop request left behind")
    st = {"wood": total, "axes": sum(p["axe"] for p in d.values()), "sharers": sum(p["wood"] > 0 for p in d.values()), "replays": sum(e["replayed"] for e in res),
          "kills": kills, "stops": stops, "worlds": sum(e["t"] == "world" for e in ev), "thief": sum(e["t"] == "welcome" and e["bot"] == "bot4" for e in ev),
          "reasons": sorted({e["reason"] for e in ev if e.get("reason")}), "lost": relay.lost if relay else 0, "dup": relay.dup if relay else 0}
    packs = "/".join(str(d.get(p, {"wood": 0})["wood"]) for p in names)
    check(not problems, f"round {i} seed={seed} net={'bad' if bad_net else 'ok'}: packs={packs} left={left} axes={st['axes']} sessions={sum(e['t'] == 'welcome' for e in ev)} "
          f"results={len(res)} replays={st['replays']} kill-9={kills} restarts={stops}" + ("" if not problems else "\n       " + "\n       ".join(problems)))
    return st

tmp = tempfile.mkdtemp(); all_ = []
ENV["HOME"] = tmp + "/home"; ENV["XDG_DATA_HOME"] = tmp + "/data"
for i in range(ROUNDS):
    s = round_(i, SEED + i, tmp)
    if s: all_.append(s)
# the rounds must really have exercised something, or a green run means nothing
tot = lambda k: sum(s[k] for s in all_); reasons = set().union(*(s["reasons"] for s in all_)) if all_ else set()
check(len(all_) == ROUNDS and tot("wood") >= 4 * ROUNDS and tot("axes") >= 3 * ROUNDS, f"coverage: {tot('wood')} wood and {tot('axes')} axes over {ROUNDS} rounds")
check(sum(s["sharers"] > 1 for s in all_) >= ROUNDS * 0.6, f"coverage: two or more players shared one tree in {sum(s['sharers'] > 1 for s in all_)}/{ROUNDS} rounds; {tot('worlds')} shared-tree updates seen")
check(tot("worlds") > 0 and tot("thief") > 0 and tot("replays") > 0 and tot("kills") > 0 and tot("stops") > 0, f"coverage: {tot('replays')} replays, {tot('kills')} kill -9, {tot('stops')} graceful restarts, stolen key used {tot('thief')} times")
check({"AlreadyConnected", "AlreadyClaimed", "TooFar", "Cooldown", "Depleted", "BadRequestId", "NotAvailable"} <= reasons, f"coverage: refusals seen {sorted(reasons)}")
if ROUNDS > 1: check(tot("lost") > 20, f"coverage: the simulated bad network lost {tot('lost')} and duplicated {tot('dup')} packets")
if failed: print("  logs kept in", tmp)
else: shutil.rmtree(tmp, ignore_errors=True)
print("NET MULTI:", "FAIL" if failed else "PASS")
sys.exit(failed)
