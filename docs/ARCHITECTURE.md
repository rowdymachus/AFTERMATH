# Architecture notes (G2)

## Coordinates and grid
- Godot axes: X east, Y up, Z south (Godot default; forward is -Z). Units: metres.
- Grid G = 2.0 m. Cell (i, j) covers x in [2i, 2i+2), z in [2j, 2j+2); a position's
  cell is floor(x / 2), floor(z / 2). -0.0 lands in cell 0.
- Rotation r: 0 = wall runs along X, 1 = wall runs along Z (a 90 degree turn about Y).
- Snap (StructureGeometry.snap): r=0 centre (2k+1, 2m) with k = floor(x/2),
  m = floor(z/2 + 0.5) (ties at .5 round up); r=1 centre (2k, 2m+1) with
  k = floor(x/2 + 0.5), m = floor(z/2).
- Edge key: "r:k:m" with the integer indices above. Unique per wall slot; used as the
  structure id for dismantle and by EnclosureRules.
- Studs to metres is a design conversion (~0.28 m/stud), not an exact equivalence.

## Intent contract (GameSession.handle_intent)
Every intent is a Dictionary with a string "kind". Unknown kinds, wrong types or
malformed ids -> "BadIntent". Extra fields are ignored. Then the movement check
(see below) runs before any action-specific check. Ids: 1-64 chars [A-Za-z0-9_:].

| kind | fields | checks (in order) | on success |
| --- | --- | --- | --- |
| harvest | node_id | cooldown 0.9 s, node exists, not depleted (regrow by real time), range, owns tool kind/tier | +yield to pack and resources[node_id] = {remaining, regrow_at} in the same commit |
| craft | station_id, recipe_id | cooldown 1 s, station, recipe, recipe fits station, range | CraftingRules.apply |
| take_tool | giver_id | giver, range, not already owned | +1 starter axe |
| place | type, x, z, r | type/number/rotation valid, cooldown 0.5 s, cap, edge free, range, ground fit (world query), player clear, fixture clear (nodes, stations, givers, spawn points), overlap (world query), enclosure | -cost, +record {type,x,y,z,r,h} |
| (preview) | read-only: `GameSession.preview_place(type, x, z, r)` via `WorldAdapter.preview()` | same checks as place except the cooldown; adds NotEnough | nothing - used only to draw the build ghost (G21, SL61-SL73) |
| dismantle | key | key string, cooldown, record exists, range | -record, +refund |

Invariants for every action:
- All checks run before any mutation. The mutation runs on a deep copy (draft).
- The draft must pass SaveSchema.check_invariants(); only then does it replace the
  live save, once. A refusal leaves the save byte-identical (tests G08, G11, slice).
- Quantities, recipes, costs, refunds, positions of fixtures and the player, ground
  height and obstacles never come from the intent.
- World queries fail closed: a missing/malformed ground answer -> NoGround; any
  overlap answer other than `false` -> Blocked; a missing physics space -> blocked.
- Single-player: this is an architecture boundary, not security. A local player can
  edit the process or the save file.

## Process roles and the server boundary (G3.0) - StoreAuthority, ServerMain, ClientMain
- Each process claims one role at startup and cannot change it: `server`
  (`-- --server --world <abs dir>`), `client` (`-- --client`), or `standalone` (default:
  the G2 single-process game, kept until the networked client replaces it).
- Only `server` and `standalone` may open a world store. In a client process
  SplitSaveStore is inert: nothing created on disk, every call answers NotServer (B02).
- ClientMain and future scripts/net/client* contain no reference to the store, backend,
  session, world adapter or file access (scanned by B03).
- ServerMain opens one world for its lifetime: lock -> load -> (first save of a new world)
  -> heartbeat -> graceful stop (refuse new work, save if dirty, release).
- Graceful stop trigger (supported, every OS): the stop file `<world dir>.stop` (or
  --stop-file). OS signals are NOT graceful: SIGTERM/SIGKILL end the process without a
  final save; that is the crash path (next server takes over the dead lock and loads the
  last saved state). Both are tested separately in tests/server_boundary.sh.
- Stop-file rules (checked BEFORE the world is touched; tested in server_boundary.sh §8):
  the stop path must be absolute, normalized and directly beside the world folder
  (else exit 6). A stop request already present at start is never deleted: the server
  refuses to start (exit 6) and leaves it for the operator, so startup can never consume
  a request; one created any time after that check is honoured (startup-race test with
  --test-startup-delay). Any entry counts (file, symlink, directory); content is never
  read. On stop a file or symlink is removed (the link, never its target); a directory
  is kept and the server exits 7 ("stopped but incomplete", lock released). A failed
  final save also gives 7, never 0. Non-root process evidence: tests/nonroot_stop.sh
  (run as an unprivileged user; it refuses to report coverage as root): unremovable
  request -> 7 + lock released; mode-000 request honoured; read-only world folder ->
  "final save ok=false", exit 7, saved files byte-identical, no temp files. Finding: in
  that last case the lock folder cannot be removed either (owner.json is), so the next
  start fails closed (LockedByOther/OwnerUnknown) until manual recovery (SAVE_RECOVERY).
- `standalone` is a TEMPORARY legacy mode (the G2 single-process game); it gets no
  network transport and is removed once the networked client plays the whole slice. Exit codes: 0 stop, 2 owned by a
  live process, 3 load refused (nothing written), 4 bad args, 5 lost the lock,
  6 stop control refused at start (nothing touched), 7 stopped but incomplete.
- Separate-process evidence: tests/server_boundary.sh (Linux): server opens + owns,
  client leaves the world tree byte-identical, second server refused and changes
  nothing, orderly stop releases, restart reloads, kill -9 -> next server takes over.

## Network protocol v0 (G3.0) - scripts/rules/protocol.gd (pure; no sockets yet)
- One JSON object per packet with "v" (=1) and "type". JSON: safe to parse (no object
  decoding), easy to log/fuzz. Client packets over 2048 ENCODED UTF-8 bytes are dropped
  unread (P11: multi-byte text is measured in bytes).
- Transport contract: one reliable ordered channel per peer for client->server, each
  packet exactly once, in order, handed unmodified to PeerGuard.admit(); "handle" results
  processed before the next packet (P14). Only an answered RateLimited consumes a seq;
  every other refusal leaves the expected seq unchanged (P12).
- Logging: refusals are counted by constant reason names (never packet text) and
  summarised at most once per 10 s per peer; floods disconnect (P13).
- C2S: hello {name, key} · intent {seq, intent} · ~~move {t, pos[3], on_floor}~~ move {n, dir[2], ms} (an input; changed 2026-12-20, see "Server-authoritative movement") · bye.
  S2C: welcome · result · world · inventory · correct · players · refuse.
- Structure bounds before any field is read: depth <= 6, <= 32 entries per array/object,
  <= 128 characters per string or key (iterative check, P10).
- PeerGuard, one per connection (a reconnect starts fresh: nothing before hello, no
  inherited seqs or results; P09). Hello first and once; token-bucket rates (intents
  10/s, moves 30/s); 20 bad/over-rate messages in 10 s -> disconnect.
- Sequence policy (P08): intent seqs start at 1 and rise by exactly 1 per connection.
  Duplicate still cached -> stored result resent, NOT executed again; cached <= 64 entries
  and <= 60 s (P06). Seen but evicted -> dropped (StaleSeq), never re-run. Skipping ahead
  -> dropped (SeqGap), expected seq unchanged. Over the rate -> answered RateLimited and
  the seq is consumed (P05). No wraparound: beyond 2^31-1 is invalid; reconnect instead.
- The intent payload is the G2 intent; GameSession still validates it (P01-P07).

## Save files (G3.0: split + journal + lock) - SplitSaveStore
- `world.json` (structures, resources, timestamps) and `player_<id>.json` (inventory) in
  the world directory; single-player id is `local`. Each is a valid SaveSchema document
  ("role": "world" / "player") written by LocalSaveBackend (temp + read-back + .bak).
- In memory GameSession still uses ONE combined document; the store splits and joins it
  (inventory quarantine entries go with the player file, the rest with the world).
- Commit: journal.json (full new content of every file, written temp + read-back +
  rename) -> write the files -> remove the journal. Load replays a journal if present,
  so a crash can never leave the world from one save and the player from another
  (tests X04-X08; conservation check planks + 4 x walls).
- `world.lock/` (a directory; creating it is atomic) with owner.json {name, token,
  generation, host, pid, heartbeat}: one game/server per world directory. Taken over ONLY
  if the owner process no longer exists on this machine, under a takeover mutex that
  re-checks the owner; a live (even frozen), foreign or unreadable owner is never
  displaced (manual force_unlock). Heartbeat is informational. Every save takes
  `world.commit/` and re-checks ownership inside it and before each file.
  Guarantees, limits, recovery: docs/SAVE_RECOVERY.md; real-process tests: tests/lock_race.sh.
- A journal that exists but cannot be proven intact (SHA-256, version, valid documents)
  FAILS CLOSED: nothing changes, the world does not open (X08: 21 cases).
- **File in use (2026-12-25):** a file that exists but cannot be opened is retried for about
  0.5 s, then refused; it is never treated as damaged. `.bak` is used only when the main file
  is missing or was read and is damaged. world.json in use -> the server does not start; a
  player file in use -> only that join is refused (B10, B11, X27).
- **Journal left behind:** a journal whose files are not all written is never dropped. It is
  finished and removed before a player file is read, and retried by the heartbeat (X28, P20-P22).
- **Lock records** (owner.json in world.lock and world.commit) are written temp + rename. If
  a stop falls in between, a whole `owner.json.tmp` counts as the record (X29-X31). Left over:
  a kill between creating the lock folder and its first record, or between removing the record
  and the folder, leaves an empty folder; it is refused (OwnerUnknown) and needs force_unlock.
- **Known limit, accepted for now:** the server is single-threaded and commits world.json with
  every unsaved player, so one player's locked file delays everyone's saves until it is
  released: about 0.5 s per attempt.
- The G2 `save.json` is migrated once (into the split files) and kept untouched as a
  backup. A broken G2 save refuses to start and nothing is written (X09, X10).
- A player file without a world file refuses to start (X11).

## Persisted world state (save v2)
- `resources[node_id] = {"remaining", "regrow_at"}` (unix seconds). No entry = full node.
- Regrowth uses real-world time (`wall_clock`), so a tree depleted before quitting is a
  stump on reload and regrows after 180 s of real time, including time the game was closed.
  Cooldowns use the session clock and are not saved.
- No regrowth scheduler or world simulation: a node is checked when it is harvested or drawn.
  With a network the server also looks once a second, only to tell the players (P27).
- **Clock limitation (local single-player):** regrowth uses the computer's wall clock.
  If the system clock is moved forward, trees regrow early; moved back, they regrow late
  (up to the stored regrow_at). No anti-cheat or time service; accepted for the slice.
  Tests never wait in real time: they inject `wall_clock` (G17 jumps 181 s).
- Stump visuals are refreshed from the session every NODE_REFRESH_SECONDS (1 s), so a
  tree regrows on screen without being chopped (SL54-SL55).
- Node ids are stable and unique: `register_node` refuses duplicates, invalid ids and
  unknown types (G19). A saved entry applies only to a registered node with that id;
  a well-formed entry for an unknown id is kept untouched and never applied (G18),
  like unknown top-level fields. Malformed entries are quarantined (s16, s17).
  Unknown entries stay inert and count toward the same cap as all entries
  (MAX_RESOURCE_NODES = 500; extra entries are quarantined).
- Duplicate keys in the save file: JSON objects hold one value per key, and Godot's
  parser keeps the LAST duplicate (pinned by s18). Duplicates are therefore collapsed,
  not detected or rejected. Accepted limitation; only a hand-edited file can have them.
- regrow_at must be a whole number of seconds in [0, 4102444800] (2100-01-01).

## Movement sanity (MovementRules, M4 core)
- WorldAdapter samples the player at 10 Hz (position, on-floor, walk speed, jump
  height, gravity) and feeds GameSession.observe_movement(). Pure rules in
  scripts/rules/movement_rules.gd; values in metres (converted from studs).
- Horizontal and upward distance budgets plus a free-fall bound. Over budget by up to
  2.25 m = Suspect (score), more = Violation: actions refused for 3 s, the character is
  put back to a trusted position from before the move (if 2.8 m+ away). 3 Violations in
  30 s = Flagged (actions refused 15 s). Nothing else happens; no kicks, no saves touched.
- Every action intent first checks MovementRules.is_plausible: refused during the 1.5 s
  grace after start/teleport, on stale samples, after a hitch (one clean sample needed),
  after a Violation or while Flagged.
- Deliberate moves by the game use WorldAdapter.teleport_player() (new baseline + grace).
- Not ported: noclip/path (M5) and hover/flight (M6) - G3 specs.
- Single-player: architecture for the G3 server process, not anti-cheat.

## Collision layers
1 ground · 2 fixtures (tree, sawhorse, rack) · 3 walls (bit value 4) · 4 player (8).
Ground raycasts: layer 1 only. Overlap query: fixtures + walls. Player collides with 1-3.

## Client display (G2 polish)
- Build mode (B): a translucent ghost follows the aim on the snapped edge; green when
  `preview_place` says OK, red otherwise, with the reason in the hint line. Left click
  places (a normal place intent; the session decides again). R rotates, Esc leaves.
- Hint line: what E / X / click would do on the thing aimed at. Reason codes are shown
  as short text (Hud.REASONS). Display only; no client code touches the save.

## Scene (G2 slice)
`scenes/main.tscn` (project main scene) -> `scripts/main.gd` builds the greybox in code. `WorldAdapter`
(trusted) owns GameSession + LocalSaveBackend, answers world queries with Jolt physics,
rebuilds wall bodies from save records, autosaves every 30 s when dirty and on window
close / scene exit. `PlayerController` and `Hud` are client side: input and display only.
If the save cannot be loaded the game does not start and writes nothing.

## G3.0 network step 1: loopback ENet hello/welcome (no gameplay)

- ServerNet (scripts/net/server_net.gd) exists only in the server role, only with
  --port, bound to 127.0.0.1 (loopback; LAN binding is a later, explicit step). Raw
  ENetConnection, no MultiplayerAPI/RPC. Channel 0 = reliable + ordered for every
  client->server packet (the transport contract); channel 1 reserved for moves.
- Each connection gets a fresh Protocol.PeerGuard; every packet goes through admit() in
  arrival order. Hello -> ServerMain.greet() (refuses ShuttingDown once stopping, and
  NameInUse) -> welcome. Intents/moves from a welcomed peer are answered NotAvailable *(as of step 1; since 2026-12-20 harvest/take_tool and move inputs are handled - see the later sections)*;
  nothing reaches GameSession over the network yet. A peer silent for 5 s is dropped
  (HelloTimeout). Every refusal is sent as {"type":"refuse","reason":<constant>} before
  the disconnect, with `server_pid` since 2026-12-25 (as in welcome; an older client ignores
  it). A hello with a wrong version, name or key is told `Version` / `BadName` / `BadKey` (P16).
- Invalid UTF-8 is rejected by Protocol.is_valid_utf8() BEFORE the engine decodes it
  (Godot otherwise prints a warning per bad packet: an attacker-driven log line).
- Graceful stop with peers: stop file -> drain (peers told ShuttingDown, new hellos
  refused, 0.5 s) -> final save -> release -> port closed -> exit 0. Exit 8: port in
  use (lock released).
- Standalone has no transport (B05 scans: only the two adapters mention ENet; only
  ServerMain creates ServerNet). ClientNet/ClientMain have no file access (B03); the
  hello key is a random per-run dev key. Persistent identity (G3 decision 4, key file)
  is DEFERRED pending the owner's decision on the identity model (ChatGPT review
  2026-12-18); no client-side file access is added.
- Adapter API decision: raw ENetConnection (not ENetMultiplayerPeer). Reason: no RPC or
  node replication is wanted; every packet already goes through Protocol + PeerGuard,
  and ENetConnection gives per-channel control directly (channel 0 reliable+ordered for
  hello/intents, channel 1 reserved for unreliable moves). B05 keeps MultiplayerAPI out.
- B06: server_net.gd has no reference to the session, store, request() or files; a move
  or intent after welcome is answered NotAvailable (tested over the wire). *(Updated 2026-12-20: B06 now checks the adapter only calls server.network_request( and server.network_move(; unapproved intents still NotAvailable via B08.)*
- Real-process evidence: tests/net_handshake.sh (27 checks) with the hostile client
  tests/net_client_cli.gd. Not covered yet: ServerMain.request() over the network
  (intents are not routed at all in this step), packet loss/reorder (loopback only),
  LAN, Windows/macOS.

## Migration G2 -> split: why side by side, and which version is active

- Decision (2026-12-19): the split files are written beside the G2 `save.json` in the
  same folder, through the normal journal commit; no separate destination folder and
  no separate switch step. The journal commit IS the atomic switch.
- Which data is active after ANY interruption (the rule `load_save` follows, in order):
  1. `journal.json` exists: intact -> replay it (split files win); damaged -> refuse.
  2. `world.json` exists -> the split files are active; `save.json` is never read again.
  3. no `world.json` but a `player_*.json` -> refuse (never start a new world under it).
  4. neither -> `save.json` (+ `.bak`) is the source: migrate it now.
  Interrupted before the journal commit -> case 4 again (source untouched, migrate
  again); after it -> case 1. There is no state where both versions are partly active.
- The G2 source is never written: X23 checks `save.json` and `save.json.bak` byte for
  byte after a crash at each journal step and after the retry. No rollback is needed
  because nothing is overwritten; "rolling back" = removing world.json/player files by
  hand (documented, never automatic).
- Owner data: the standalone build uses `user://saves/g3_dev`; the owner's real G2
  save in `saves/slot_1` is not opened, migrated or changed by this build.
- Evidence: in-process injected crashes (X04-X08, X13, X23), real process kills
  (server_boundary SIGTERM/kill -9, lock_race writer killed mid-save), power loss NOT
  covered (no fsync / directory sync).

## G3.0 local lifecycle (client starts its own server) - built 2026-12-19

- `--client --play-local`: LocalPlay starts ONE child server (same Godot binary,
  `--headless -- --server --world <user://saves/g3_net_dev> --port P --idle-stop-seconds 60`),
  connects, and counts a welcome only if `server_pid` in it is its own child (a foreign
  server already on the port was found to welcome the client otherwise). Port taken
  (child exit 8) -> next port, 10 tries. Child exits before welcome -> its exit code is
  reported, client exit 9; never a fallback to files or standalone.
- Quit: bye -> ClientStopRequest (create-only mkdir of `<world>.stop`) -> wait 10 s ->
  child exit 0/7 reported; a child still running is left running (exit 12), never killed.
- Server death under the client: reported, client exit 9, nothing written by the client.
- Client death: the server notices the vanished peer (ENet peer timeout ~2-4 s on
  loopback) and stops itself after `--idle-stop-seconds` with a graceful save; the world
  is kept and reopened by the next session.
- The client's only filesystem capability (owner-approved 2026-12-19): ClientStopRequest,
  no path argument, fixed DEV path, mkdir only (fails on anything already there,
  including a symlink), refuses a symlinked parent. The server removes an EMPTY directory
  request with rmdir; a non-empty directory is kept and the stop is reported incomplete
  (exit 7). B03 allows exactly that file and those calls; B07 tests it in-process
  (repeat, pre-existing file untouched, symlink not followed, symlinked parent refused);
  tests/nonroot_stop.sh: no permission -> CannotCreate, nothing created;
  tests/lifecycle.sh: two simultaneous requests -> one created, one Exists, one stop.
- Evidence: tests/lifecycle.sh (13 checks, separate processes, throwaway user folder).
  Windows: tests/windows/run_checks.ps1 (27 checks, real processes, throwaway user folder).
  Not covered: the editor.
- **Refused joins (2026-12-25):** a refusal that waiting cannot fix (damaged profile, full world,
  wrong version, bad or taken name, bad key) is shown at once in plain words, exit 9. Temporary
  ones (AlreadyConnected, ProfileBusy, WorldBusy, SaveFailed, ShuttingDown) keep waiting, and the
  timeout then says why (unit B10 in test_server_boundary).

## G3.0 first gameplay network intent: HARVEST (owner approval 2026-12-20)

- Only `harvest` crosses the socket. ServerNet hands every intent to
  `ServerMain.network_request(peer, intent)`; `network_gate` (pure, B08) allows only kinds in
  `NETWORK_INTENTS = ["harvest"]` from the session owner (first welcomed name, freed when
  that peer leaves); anything else -> NotAvailable / WrongSession / BadIntent /
  ShuttingDown. Then `request()` -> `GameSession.handle_intent()` validates: cooldown,
  known node, depleted, range (server-held position), tool. A success is SAVED before the
  reply is sent. Results are cached per connection by seq (PeerGuard): a resent seq is
  replayed, never executed twice; over-rate intents get RateLimited.
- The server builds its own world from the shared `HeartlandLayout` (same as the
  standalone scene). The player position is SERVER-held (spawn): movement over the
  network is not approved, so a real client is TooFar from the oak. Tests use server-side
  DEV fixtures `--test-player-pos` and `--test-give-tool` (taking a tool is not a network
  action yet). No client can set either.
- Welcome carries `you = {wood, nodes}` for the session owner (reconciliation view).
- **Request ids and their horizon (RequestLedger v2, 2026-12-20):** ids are
  `"<epoch>:<n>"`. The server ISSUES the epoch in each welcome to the session owner and
  saves it first (never reissued, even after a restart); the client picks increasing n and
  REUSES the id on retry. Server order: malformed or never-issued epoch -> BadRequestId;
  recorded -> replayed (never executed again); outside the retention horizon ->
  RequestExpired (never executed, never treated as new); else new. Horizon: the last 16
  epochs, and per epoch the last 64 state-changing requests (an id at or below the
  eviction floor is expired). The record is in the PLAYER file in the same commit as the
  change. Refusals are not recorded: the same id retried later is re-evaluated (may
  succeed once, then replays); a new action needs a new n. Guarantee, stated precisely:
  exactly-once for ids inside the horizon; ids outside it are refused.
  ~~Known edge: a CORRUPT ledger is reset to next_epoch=1 (logged); an old client still
  holding a pre-corruption epoch could then collide. DEV-only risk, documented.~~
  Closed 2026-12-20d: a damaged or v1 ledger is replaced by an empty one whose epochs start
  at a millisecond-clock base (ids up to 15 digits), above every epoch issued before, so
  a pre-reset id answers RequestExpired however many reconnects follow (unit L08, which
  also covers a second reset). Epoch lifecycle: issued in the welcome and saved first;
  retained for the last 16; an id of a retired or never-retained epoch below next_epoch
  -> RequestExpired; at or above next_epoch -> BadRequestId; neither ever executes.
  Process evidence: net_harvest "old request id after 17 newer epochs" + "after a restart".
- Competing requests for the last unit (single owner, arrival order - NOT multi-player
  fairness): the single-threaded session decides strictly in order; one wins, the other gets a deterministic refusal (Cooldown at the same instant,
  Depleted later); a replay of the winner's rid returns its recorded result.
- Evidence: tests/net_harvest.sh (separate processes, loopback): success + immediate save,
  duplicate seq executed once, spam (RateLimited + Cooldown, <=1 success), unknown/bad/
  missing ids and other kinds refused, over-long id dropped at the edge, WrongSession,
  TooFar, NoTool, depletion, reconnect snapshot, graceful restart, kill -9 after a
  harvest keeps it. Unit B08 (gate). Not covered: Windows, packet loss, LAN.

## Starter axe over the network: a durable one-time claim (owner approval 2026-12-20)

- `take_tool` {giver_id: "rack_1", rid} is the second approved network intent
  (`ServerMain.NETWORK_INTENTS == ["harvest", "take_tool"]`). The same gate applies: session
  owner only, request-id ledger v2 (replays are answered from the record, never run twice).
- The claim is `claims.starter_axe = true` in the PLAYER doc, written in the SAME commit as
  the axe. Once claimed, a take is refused `AlreadyClaimed` forever, even if the axe is
  later gone (there is no drop/trade/sell/destroy/inventory API over the network at all).
- Invariant (checked in every commit): holding the starter axe implies the claim is
  recorded. A commit that breaks it is refused `Invariant` and nothing is saved.
- Migration: an older save that holds the axe but has no claim record is read as claimed
  (`GameSession.normalize_claims`); odd claim values count as claimed (fail closed).
- Evidence: unit G07/G22/G23; process `tests/net_axe.sh` (15 checks: take, AlreadyClaimed,
  cross-connection replay, WrongSession, restart, cooldown path, TooFar, migration).

## Server-authoritative movement over loopback (owner approval 2026-12-20)

- Wire: `move {n, dir: [x, z], ms}` - an INPUT. `|dir| <= 1`, `1 <= ms <= 200`, `n >= 1`.
  A move carrying `pos`/`position` is rejected at the protocol edge (`PositionNotAccepted`);
  bad shapes are `BadMoveSeq` / `BadDir` / `BadMoveTime`. Teleporting is impossible by
  construction: no position input exists.
- `ServerMotion` (pure) integrates: walk speed 5 m/s; a time credit that refills at SERVER
  time and is capped at 0.25 s, so any burst of inputs moves at most
  `5 x (elapsed + 0.25)` metres. Velocity may change instantly within the speed cap (no
  separate acceleration model; the cap is what bounds distance).
- Order: `n` must increase per connection; old or repeated `n` -> `StaleMove`, nothing
  moves. No credit -> `TooFast`. The move rate limit (30/s) and strikes still apply.
- World: flat ground (y = 0); circles around the oak (0.6 m), saw (0.9 m) and rack (0.8 m)
  plus a 0.4 m player radius cannot be entered; a +-30 m square bound.
- Only the session owner moves (`WrongSession` otherwise). The reply is
  `correct {n, ok, reason, pos}` with the server position.
- Reconnect keeps the position (new `n` numbering, no banked credit). A server restart
  starts at spawn: the position is not saved in this DEV slice.
- Evidence: unit V01-V05 and the protocol P-tests; process `tests/net_move.sh` (~~15~~ 16 checks as of 2026-12-20d,
  including the real loop spawn -> rack -> take axe -> oak -> harvest with inputs only,
  a 40-input speed hack, a position-carrying packet, stale n, reconnect, restart, collider
  and bound).
- Tunnelling (fixed 2026-12-20d after review): a 200 ms input moves up to 1.0 m, which
  equals the oak's blocking radius (0.6 + 0.4), so a step ending at or past a centre was
  pushed out the far side. Each step is now split into sub-steps of <= 0.25 m
  (`MAX_SUBSTEP`, asserted below every collider's blocking radius), each resolved.
  Unit V06 (every collider x 16 directions from the rim at max step), V07 (zero and
  diagonal input, clock going backwards, ms cannot mint time, a 10 s hitch, out-of-range
  inputs), V08 (bound contact on every side). Scope stays flat ground: no slopes, jumping,
  vertical motion, moving obstacles, multi-peer fairness.
- NOT done: client-side prediction/reconciliation in the playable scene; the G2 scene
  still moves locally. Only the separate-process test client drives server movement.

## Native stop helper `tools/stopctl` (workstream 3; built 2026-12-20d, wired in 2026-12-20e)

- C, POSIX only (`tools/stopctl/build.sh`; build output git-ignored). Ops: probe,
  request, consume, check. The caller gives only the world directory; the entry name
  `<world>.stop` is derived inside. The world must be a real directory (not a link)
  holding `world.json` or `world.lock`.
- Every component from `/` is opened with openat(O_NOFOLLOW|O_DIRECTORY); a symlink is
  refused. Entry operations are fd-relative to the pinned parent (mkdirat create-only;
  fstatat no-follow; unlinkat). consume removes only an empty dir or regular file owned by
  this uid, or a symlink itself (never its target); fifo/socket/device refused.
- Parent replacement after pinning is DETECTED (re-walk + dev/inode compare ->
  ParentChanged), not prevented: the operation happened in the pinned original directory.
- Platforms without these primitives: the file refuses to compile (no fallback). Windows
  has no build; it must be treated as unsupported (fail closed) when wired in.
- Evidence (native helper class, standalone): tests/stopctl.sh, 35 checks as root and 34
  as an unprivileged user (one root-only ownership case), including three races
  (parent flip x400, entry flip x400, concurrent requesters x50). Planted bugs caught.
- ~~The Godot stop path does NOT use it yet, so the stop path is still NOT race-free.~~
- **Default changed 2026-12-22 (ChatGPT review): native-required, fail closed.** The `auto`
  mode described just below no longer exists; an unknown mode counts as `native`.
  `AFTERMATH_STOP_MODE=fallback` is the only way to the weaker GDScript path (developer/test,
  always labelled NOT race-free). Helper missing: the client refuses the request
  (NativeUnavailable); a server starts only if it has its own graceful end (idle stop or
  run time), prints "stop control UNAVAILABLE", refuses a stop entry and never consumes it;
  with no such end it exits 6. A custom --stop-file is refused the same way.
  So on Windows today: no graceful stop request. The local child server ends by its idle stop.
- Guarantee, exact wording: operations are pinned to the opened parent folder and cannot be
  redirected through a symlink during the helper operation; a parent rename/replacement is
  detected and reported, not prevented. The lifecycle as a whole is not called race-free.
- *(History, 2026-12-20e:)* Wired in 2026-12-20e (`scripts/net/native_stop.gd`, `NativeStop`). AFTERMATH_STOP_MODE:
  `auto` (default) = helper when its probe succeeds, else the GDScript path, which is
  printed as "GDScript fallback: NOT race-free"; `native` = helper required, otherwise the
  server exits 6 before touching the world and the client refuses (NativeUnavailable);
  `fallback` = always GDScript (tests). The server prints which one it uses on
  "stop control ok". A custom --stop-file cannot use the helper (fallback, or refused in
  `native`). Helper location: AFTERMATH_STOPCTL, else res://tools/stopctl/build/stopctl.
- What "race-free" means here, precisely: on Linux with the helper, the request/removal
  cannot be redirected through a symlink in the path or at the entry, and acts only in the
  pinned parent folder. A parent folder renamed away mid-operation is detected
  (ParentChanged -> server exit 7 / client reason ParentChanged), not prevented. The
  server's PRESENCE polling (does a request exist?) still uses Godot file checks; it only
  decides to stop, never removes anything.
- Windows: no helper build -> `auto` uses the labelled fallback (NOT race-free); `native`
  refuses. macOS: the C file should build (POSIX) but has NOT been built or tested.
- Evidence through Godot: tests/stop_race_native.sh (12 checks; the race window comes
  from the TEST build `stopctl_testhooks`, which build.sh proves is absent from
  `stopctl`). tests/stop_race.sh is pinned to `fallback` and documents that path.

## Several players in one world (G3.1, owner approval 2026-12-23, DEV, loopback)

- **Who:** the `key` in hello decides the player, the name is only a label. The client keeps
  one random key in `user://dev_identity.key` (`DevIdentity`). NOT security: whoever has the
  file is that player. No accounts. A damaged key file is reported and never replaced.
- **Files:** `player_k<hash of the key>.json` per player (pack, axe claim, request ledger);
  the key itself is never stored in the world or logged. `world.json` holds everything
  shared. At most 32 profiles per world (`WorldFull`).
- **One truth for shared state:** ServerMain owns the only world document; a player's
  GameSession borrows structures/resources for one request (`_with_world`). Requests run one
  at a time, so the last unit of a tree goes to exactly one player.
- **One commit per change:** `save_docs` journals world.json plus every player with unsaved
  changes. A crash can never separate a tree from its wood; a player whose save failed goes
  out with the next save.
- **Joining:** same key twice -> `AlreadyConnected`; name taken -> `NameInUse`; damaged
  profile -> `ProfileUnreadable` (checked once per server run, never replaced); profile in use
  by another program -> `ProfileBusy` and world.lock/owner.json in use -> `WorldBusy` (P26)
  (both temporary, tried again at the next hello); player files
  without world.json -> the world does not open.
- **Old single-player pack:** `player_local.json` is handed to the FIRST new player who
  joins, once (`local_profile_adopted_by` in world.json, same commit). The old file is never
  changed or deleted. An older build still reads that old file, so going back shows the old
  state, not newer progress. Once adoption is recorded a damaged or busy player_local file no
  longer matters; before that the world refuses to open and the files stay untouched (X32, P25).
- **What others see:** after a harvest the other players get `world {nodes}` (units left).
  When a tree has grown back, every joined player gets the same message once (P27).
  Players do not see each other and do not block each other. Positions are per player and
  not saved.
- **Evidence:** unit P01-P27; `tests/net_multi.py` (4 players + a stolen key, kill -9,
  restarts, simulated packet loss); `tests/upgrade.sh` (real b040acf build -> this build);
  `tests/windows/run_checks.ps1` (kill as world.commit appears, restart, join without loss).
- **Not done:** a second visible client joining from the game window, players on screen,
  crafting/building over the network, LAN, real accounts.

## The playable networked scene (2026-12-22, DEV, loopback)

`godot --path <project> -- --client --play-local`: LocalPlay starts its own child server and,
once welcomed by THAT child (pid checked), shows `NetScene`.

- **Input only.** Keyboard/mouse -> `ClientMotion` -> `move {n, dir, ms}`, at most 20/s (the
  server allows 30/s). The shown position is the server's last answer plus the unanswered
  inputs replayed with the same pure rule (`ServerMotion.advance`). Every `correct` replaces
  the base position. After 10 unanswered inputs (~0.5 s) the client stops and waits.
- **Actions.** E sends the two already approved intents (`take_tool`, `harvest`) with a
  server-issued request id; the pack shows only what the server reported. No jump, building,
  crafting or saving in this scene.
- **Connection lost, child alive:** reconnect to the same child for up to 12 s (same
  position; the pack comes from the new welcome). An action whose reply was lost is not
  resent; the new welcome shows what really happened. **Child gone:** reported, exit 9, never
  restarted, no local rules.
- **Closing the window** stops the child through the native stop request, then exits. No
  helper: the stop is refused and reported, the child is left running (exit 12), never killed.
- **Bad answers change nothing (2026-12-22b):** a correction counts once, only for an input
  sent on this connection, only with a well-formed finite position (M07, M08).
- **No orphans (2026-12-22b):** LocalPlay always gives its child an idle stop of 1-600 s
  ("off" becomes 60 s). A server without stop control starts only with an own end of at most
  3600 s (B09).
- Boundary test B03 now scans every file in scripts/client except the standalone
  player_controller.gd. `Greybox` holds the shared temporary art. The standalone G2 scene
  (main.gd) still exists and still moves locally.
- Evidence: unit M01-M06; `tests/play_scene.sh` (real processes, scripted input at the point
  where the keyboard is read); `tests/window_input.sh` (real window, real key/mouse events on
  a Linux virtual screen; not a human play test, not Windows).

## What the player sees and hears (2026-12-26)

- Only a client with a window loads any of it (`NetScene.present`); a server, a headless client
  and the tests of the rules never touch `assets/` (F06, tests/feel_cli.gd). Nothing here is
  sent, saved or decided (F05).
- **Results drive it.** `NetScene._confirmed` / `_refused` run once per answer to a request of
  ours: chop -> chips, camera kick, chop and pickup sound, sparkle, "+2 Wood"; last unit -> the
  tree tips, dust when it lands, a stump stays; refusal -> error sound and plain words only.
  The camera kick plays on the confirmed chop, not on the key press. It uses roll and picture
  offset, so the aim ray stays put. Off: K, or `camera_kick` on scenes/play_local.tscn.
- **Not saved yet:** `saved` false in a result shows the box, true clears it, no `saved` leaves it.
  When a save that had failed works later, the server says so with the existing `world` message
  (`{"saved": true}`, F04); a welcome clears it too (the server saves before it sends one).
- **Waiting screen:** scenes/play_local.tscn shows every `LocalPlay.status` text; exit codes in
  plain words, the console keeps the exact ones.
- **Other players:** their last chop turns the tree into a stump. No sound or effect for them.
- **Sounds folder missing** (`assets/audio/sounds`, not published): one console line, then silence.

## Stop-request replacement races (closed 2026-12-20)

- Server: `ServerMain.consume_stop_request` checks the entry AND that its folder is not a
  symlink, then RE-CHECKS both immediately before the removal; any change (kind, content,
  folder) -> nothing removed, exit 7. Without the re-check, tests/stop_race.sh shows the
  real damage: a symlink request is unlinked and, worse, an identically named empty
  directory in ANOTHER folder is removed through a swapped parent.
- Client: re-checks its parent after the mkdir and reports ParentChanged; it has no
  delete capability, so at most one empty directory may exist at a swapped target.
- NOT race-free: residual (documented, not closable in GDScript without fd-relative calls): the few
  microseconds between the final re-check and the rmdir/unlink syscall. An attacker
  needs write access to the user's own saves folder (same user) to use it.
- Evidence: tests/stop_race.sh, 7 checks with test-only windows
  (`--test-stop-consume-delay`, `--test-request-window`).
