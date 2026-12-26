// End-to-end test of the multiplayer backend against the local emulators.
//
//   cd functions && npm run test:e2e
//
// Plays real matches over HTTP exactly as the app does: sign up, lobby, ready, moves.
import assert from "node:assert/strict";
import { execFile } from "node:child_process";
import { test } from "node:test";
import { promisify } from "node:util";

const PROJECT = "tycooniosgame";
const FN = `http://127.0.0.1:5001/${PROJECT}/us-central1`;
const AUTH = "http://127.0.0.1:9099/identitytoolkit.googleapis.com/v1";
const RTDB = "http://127.0.0.1:9000";
const FIRESTORE = `http://127.0.0.1:8080/v1/projects/${PROJECT}/databases/(default)/documents`;
const RANKS = ["3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A", "2"];
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

async function signUp() {
  const res = await fetch(`${AUTH}/accounts:signUp?key=test`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ returnSecureToken: true }),
  });
  const { idToken, localId } = await res.json();
  return { token: idToken, uid: localId };
}

async function call(player, name, data) {
  const res = await fetch(`${FN}/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${player.token}` },
    body: JSON.stringify({ data: { protocol: 2, ...data } }),
  });
  const body = await res.json();
  if (body.error) throw Object.assign(new Error(body.error.message), { status: body.error.status });
  return body.result;
}

const rtdbUrl = (path, query = "") => `${RTDB}/${path}.json?ns=${PROJECT}-default-rtdb${query}`;

/** Reads with admin rights and joins the public half with every hand. */
async function readGame(id) {
  const stored = await (await fetch(rtdbUrl(`games/${id}`), { headers: { Authorization: "Bearer owner" } })).json();
  if (!stored) return null;
  const { public: table, hands } = stored;
  assert.deepEqual(Object.keys(stored).sort(), ["hands", "public"]);
  for (const [uid, player] of Object.entries(table.players)) {
    assert.ok(!("hand" in player), "a hand is on the table");
    player.hand = hands[uid].cards ?? [];
    assert.equal(player.handCount, player.hand.length, "public count disagrees with the hand");
    assert.equal(hands[uid].moveCount, table.moveCount, "halves are from different moves");
  }
  return table;
}

/** Reads as a signed-in player, the way the app does. */
async function readAs(player, path) {
  const res = await fetch(rtdbUrl(path, `&auth=${player.token}`));
  return { status: res.status, data: await res.json() };
}

async function readLobby(id) {
  const res = await fetch(`${FIRESTORE}/lobbies/${id}`, { headers: { Authorization: "Bearer owner" } });
  const { fields } = await res.json();
  return {
    status: fields.status.stringValue,
    maxPlayers: Number(fields.maxPlayers.integerValue),
    hostUid: fields.hostUid.stringValue,
    players: (fields.players.arrayValue.values ?? []).map((v) => v.mapValue.fields.uid.stringValue),
  };
}

const rankOf = (card) => (card.startsWith("JKR") ? 13 : RANKS.indexOf(card.slice(0, -1)));

/** Weakest legal move, or pass. */
function pickMove(game, uid) {
  const hand = [...(game.players[uid].hand ?? [])].sort((a, b) => rankOf(a) - rankOf(b));
  const top = game.currentTrick?.at(-1);
  if (!top) return { type: "play", cards: hand.filter((c) => rankOf(c) === rankOf(hand[0])) };
  const natural = top.find((c) => !c.startsWith("JKR"));
  if (!natural) return { type: "pass" };
  const beats = (r) =>
    r === 13 || (game.isRevolutionActive ? r < rankOf(natural) : r > rankOf(natural));
  for (const card of hand) {
    const group = hand.filter((c) => rankOf(c) === rankOf(card));
    if (beats(rankOf(card)) && group.length >= top.length) {
      return { type: "play", cards: group.slice(0, top.length) };
    }
  }
  return { type: "pass" };
}

function assertCardsUnique(game) {
  const cards = Object.values(game.players).flatMap((p) => p.hand ?? []);
  assert.equal(new Set(cards).size, cards.length, "a card exists twice");
}

async function playToEnd(lobbyId, humans) {
  const byUid = new Map(humans.map((h) => [h.uid, h]));
  let lastMove = 0;
  for (let i = 0; i < 1500; i++) {
    const game = await readGame(lobbyId);
    assert.ok((game.moveCount ?? 0) >= lastMove, "moveCount went backwards");
    lastMove = game.moveCount ?? 0;
    if (game.status !== "in_progress") return game;
    assertCardsUnique(game);
    const player = byUid.get(game.currentPlayerUid);
    if (!player) { await sleep(150); continue; }
    await call(player, "submitAction", { lobbyId, action: pickMove(game, player.uid) });
  }
  assert.fail("game never finished");
}

function assertFinished(game, playerCount) {
  assert.equal(game.status, "finished");
  for (const round of ["r1", "r2", "r3"]) {
    const ranks = Object.values(game.roundResults[round]).sort();
    assert.deepEqual(ranks, Array.from({ length: playerCount }, (_, i) => i + 1));
  }
}

async function startPrivateGame(count) {
  const humans = await Promise.all(Array.from({ length: count }, signUp));
  const { lobbyId, inviteCode } = await call(humans[0], "createLobby", { maxPlayers: count });
  await Promise.all(humans.slice(1).map((h) => call(h, "joinWithCode", { inviteCode })));
  await Promise.all(humans.map((h) => call(h, "setReady", { lobbyId })));
  return { humans, lobbyId, inviteCode };
}

for (const count of [2, 3, 4]) {
  test(`private ${count}-player match plays all three rounds`, async () => {
    const { humans, lobbyId } = await startPrivateGame(count);
    assert.equal((await readLobby(lobbyId)).status, "in_progress");
    assertFinished(await playToEnd(lobbyId, humans), count);
  });
}

test("simultaneous joins never overfill or drop a player", async () => {
  const [host, ...others] = await Promise.all(Array.from({ length: 6 }, signUp));
  const { lobbyId, inviteCode } = await call(host, "createLobby", { maxPlayers: 4 });
  const results = await Promise.allSettled(
    others.map((o) => call(o, "joinWithCode", { inviteCode: ` ${inviteCode.toLowerCase()} ` }))
  );
  const joined = others.filter((_, i) => results[i].status === "fulfilled").map((o) => o.uid);
  assert.equal(joined.length, 3);
  assert.deepEqual((await readLobby(lobbyId)).players.sort(), [host.uid, ...joined].sort());
});

test("double-tapped ready deals only once and the game exists before it is announced", async () => {
  const humans = await Promise.all([signUp(), signUp()]);
  const { lobbyId, inviteCode } = await call(humans[0], "createLobby", { maxPlayers: 2 });
  await call(humans[1], "joinWithCode", { inviteCode });
  const taps = [...humans, ...humans].map((h) => call(h, "setReady", { lobbyId }).catch((e) => e));
  let done = false;
  const watcher = (async () => {
    let dealt;
    while (!done) {
      const [lobby, game] = [await readLobby(lobbyId), await readGame(lobbyId)];
      if (lobby.status === "in_progress") assert.ok(game, "announced before dealing");
      if (game) {
        const hands = JSON.stringify(humans.map((h) => game.players[h.uid].hand));
        dealt ??= hands;
        assert.equal(hands, dealt, "hands were dealt twice");
      }
    }
    return dealt;
  })();
  await Promise.all(taps);
  await sleep(300);
  done = true;
  assert.ok(await watcher);
});

test("a deal made for different players is thrown away, not joined", async () => {
  // What's left behind when someone leaves while the cards are being dealt.
  const [a, b, gone] = await Promise.all([signUp(), signUp(), signUp()]);
  const { lobbyId, inviteCode } = await call(a, "createLobby", { maxPlayers: 2 });
  await call(b, "joinWithCode", { inviteCode });
  await fetch(rtdbUrl(`games/${lobbyId}`), {
    method: "PUT",
    headers: { Authorization: "Bearer owner" },
    body: JSON.stringify({
      public: { status: "in_progress", updatedAt: Date.now(), playerOrder: [a.uid, gone.uid] },
    }),
  });
  await call(a, "setReady", { lobbyId });
  await assert.rejects(call(b, "setReady", { lobbyId }), /Players changed/);
  assert.notEqual((await readLobby(lobbyId)).status, "in_progress");

  await call(b, "setReady", { lobbyId });
  assert.equal((await readLobby(lobbyId)).status, "in_progress");
  assert.deepEqual([...(await readGame(lobbyId)).playerOrder].sort(), [a.uid, b.uid].sort());
});

test("abandoning ends a live game once and never rewrites a finished one", async () => {
  const { humans, lobbyId } = await startPrivateGame(2);
  await call(humans[0], "abandonGame", { lobbyId });
  assert.equal((await readGame(lobbyId)).status, "abandoned");
  await assert.rejects(call(humans[1], "abandonGame", { lobbyId }));
});

test("illegal moves are rejected and duplicate submissions apply once", async () => {
  const { humans, lobbyId } = await startPrivateGame(2);
  const game = await readGame(lobbyId);
  const current = humans.find((h) => h.uid === game.currentPlayerUid);
  const waiting = humans.find((h) => h !== current);
  const card = game.players[current.uid].hand.find((c) => !c.startsWith("8") && !c.startsWith("JKR"));
  const submit = (who, action) => call(who, "submitAction", { lobbyId, action });

  await assert.rejects(submit(waiting, { type: "pass" }), { status: "FAILED_PRECONDITION" });
  await assert.rejects(submit(current, { type: "pass" }), { status: "FAILED_PRECONDITION" });
  await assert.rejects(submit(current, { type: "play", cards: [card, card] }), { status: "INVALID_ARGUMENT" });
  await assert.rejects(submit(current, { type: "play", cards: "3D" }), { status: "INVALID_ARGUMENT" });

  const play = { type: "play", cards: [card] };
  const results = await Promise.allSettled([submit(current, play), submit(current, play), submit(current, play)]);
  assert.equal(results.filter((r) => r.status === "fulfilled").length, 1);
  assert.equal((await readGame(lobbyId)).currentTrick.length, 1);
});

test("leaving a started lobby does not reopen it; last human out closes it", async () => {
  const { humans, lobbyId } = await startPrivateGame(2);
  await call(humans[0], "leaveLobby", { lobbyId });
  assert.equal((await readLobby(lobbyId)).status, "in_progress");

  const solo = await signUp();
  const open = await call(solo, "createLobby", { maxPlayers: 3 });
  await call(solo, "leaveLobby", { lobbyId: open.lobbyId });
  assert.equal((await readLobby(open.lobbyId)).status, "cancelled");
  await assert.rejects(call(solo, "createLobby", { maxPlayers: 9 }), { status: "INVALID_ARGUMENT" });
});

test("quick play fills with bots and the match finishes", async () => {
  const human = await signUp();
  const { lobbyId } = await call(human, "joinQueue", { maxPlayers: 4 });
  assert.equal((await call(human, "joinQueue", { maxPlayers: 4 })).lobbyId, lobbyId);
  await Promise.all([1, 2].map(() => call(human, "fillWithBots", { lobbyId })));
  assert.equal((await readLobby(lobbyId)).players.length, 4);
  assertFinished(await playToEnd(lobbyId, [human]), 4);
});

test("usernames can only be claimed or released by their owner", async () => {
  const [owner, thief] = await Promise.all([signUp(), signUp()]);
  const write = (player, method, uid) =>
    fetch(`${FIRESTORE}/usernames/name_${owner.uid.toLowerCase()}`, {
      method,
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${player.token}` },
      body: method === "DELETE" ? undefined : JSON.stringify({ fields: { uid: { stringValue: uid } } }),
    }).then((r) => r.status);
  assert.equal(await write(thief, "PATCH", owner.uid), 403);
  assert.equal(await write(owner, "PATCH", owner.uid), 200);
  assert.equal(await write(thief, "PATCH", thief.uid), 403);
  assert.equal(await write(thief, "DELETE"), 403);
  assert.equal(await write(owner, "DELETE"), 200);
});

test("players see their own cards and the table, and nothing else", async () => {
  const { humans: [me, rival], lobbyId } = await startPrivateGame(2);
  const outsider = await signUp();
  const game = await readGame(lobbyId);

  const table = await readAs(me, `games/${lobbyId}/public`);
  assert.equal(table.status, 200);
  const text = JSON.stringify(table.data);
  for (const card of Object.values(game.players).flatMap((p) => p.hand)) {
    assert.ok(!text.includes(`"${card}"`), `${card} leaked`);
  }
  assert.deepEqual((await readAs(me, `games/${lobbyId}/hands/${me.uid}`)).data.cards, game.players[me.uid].hand);

  for (const [who, path] of [
    [me, `games/${lobbyId}/hands/${rival.uid}`],
    [me, `games/${lobbyId}/hands`],
    [me, `games/${lobbyId}`],
    [me, "games"],
    [outsider, `games/${lobbyId}/public`],
    [outsider, `games/${lobbyId}/hands/${me.uid}`],
    [outsider, `emotes/${lobbyId}`],
  ]) {
    assert.equal((await readAs(who, path)).status, 401, path);
  }

  const put = (who, path, body) =>
    fetch(rtdbUrl(path, `&auth=${who.token}`), { method: "PUT", body: JSON.stringify(body) }).then((r) => r.status);
  assert.equal(await put(me, `games/${lobbyId}/hands/${me.uid}/cards`, ["2S"]), 401);
  assert.equal(await put(me, `games/${lobbyId}/public/status`, "finished"), 401);
  const emote = { emoji: "🔥", ts: Date.now() };
  assert.equal(await put(me, `emotes/${lobbyId}/${me.uid}`, emote), 200);
  assert.equal((await readAs(rival, `emotes/${lobbyId}`)).status, 200);
  assert.equal(await put(outsider, `emotes/${lobbyId}/${outsider.uid}`, emote), 401);
});

test("the cleanup query finds games stored in the old shape", async () => {
  const headers = { Authorization: "Bearer owner" };
  await fetch(rtdbUrl("games/old-shape"), {
    method: "PUT", headers, body: JSON.stringify({ status: "finished", updatedAt: 1 }),
  });
  const { lobbyId } = await startPrivateGame(2);
  const query = `&orderBy="public/updatedAt"&endAt=${Date.now() - 86_400_000}`;
  const stale = await (await fetch(rtdbUrl("games", query), { headers })).json();
  assert.ok("old-shape" in stale);
  assert.ok(!(lobbyId in stale));
});

test("apps that can't read private hands are told to update", async () => {
  const old = await signUp();
  for (const [name, data] of [
    ["createLobby", { maxPlayers: 2 }],
    ["joinQueue", { maxPlayers: 2 }],
    ["joinWithCode", { inviteCode: "ABCDEF" }],
  ]) {
    for (const protocol of [undefined, 1]) {
      await assert.rejects(call(old, name, { ...data, protocol }), {
        status: "FAILED_PRECONDITION",
        message: "Please update Tycoon from the App Store to play online.",
      });
    }
  }
});

test("a friendship needs a request its owner really sent", async () => {
  const [ann, bob, eve] = await Promise.all([signUp(), signUp(), signUp()]);
  const root = `projects/${PROJECT}/databases/(default)/documents`;
  const field = (v) => (typeof v === "number" ? { integerValue: String(v) } : { stringValue: v });
  const set = (path, data, mask) => ({
    update: {
      name: `${root}/${path}`,
      fields: Object.fromEntries(Object.entries(data).map(([k, v]) => [k, field(v)])),
    },
    ...(mask && { updateMask: { fieldPaths: Object.keys(data) }, currentDocument: { exists: true } }),
  });
  const commit = (who, ...writes) =>
    fetch(`${FIRESTORE}:commit`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${who.token}` },
      body: JSON.stringify({ writes }),
    }).then((r) => r.status);
  const entry = (owner, friend) => `players/${owner.uid}/friends/${friend.uid}`;
  const profile = (name) => ({ username: name, emoji: "😎", level: 1 });
  const request = (id, from, to) => set(`friendRequests/${id}`, { fromUid: from.uid, toUid: to.uid, status: "pending" });
  const status = (id, value) => set(`friendRequests/${id}`, { status: value }, true);
  const accept = (id, from, to) => [
    set(entry(to, from), { ...profile("sender"), requestId: id }),
    set(entry(from, to), { ...profile("accepter"), requestId: id }),
    status(id, "accepted"),
  ];
  const id = `req_${ann.uid}`;

  // Eve can't add herself: no request, a made-up one, one she sent, or somebody else's.
  assert.equal(await commit(eve, set(entry(ann, eve), profile("eve"))), 403);
  assert.equal(await commit(eve, set(entry(ann, eve), { ...profile("eve"), requestId: "nope" })), 403);
  assert.equal(await commit(eve, request(`fake_${id}`, ann, eve)), 403);
  assert.equal(await commit(eve, request(`own_${id}`, eve, ann)), 200);
  assert.equal(await commit(eve, set(entry(ann, eve), { ...profile("eve"), requestId: `own_${id}` })), 403);

  assert.equal(await commit(ann, request(id, ann, bob)), 200);
  assert.equal(await commit(eve, set(entry(ann, eve), { ...profile("eve"), requestId: id })), 403);
  // The recipient can't rewrite who a request is from, or use it without accepting it.
  assert.equal(await commit(bob, set(`friendRequests/${id}`, { fromUid: eve.uid }, true)), 403);
  assert.equal(await commit(bob, set(entry(ann, bob), { ...profile("bob"), requestId: id })), 403);

  assert.equal(await commit(bob, ...accept(id, ann, bob)), 200);
  assert.equal(await commit(bob, set(entry(ann, bob), { username: "bobby", level: 2 }, true)), 200);
  assert.equal(await commit(bob, set(entry(ann, bob), { addedAt: "forged" }, true)), 403);
  assert.equal(await commit(bob, status(id, "pending")), 403);

  // Unfriending works from either side, and the used request doesn't let Bob back in.
  assert.equal(await commit(ann, { delete: `${root}/${entry(ann, bob)}` }, { delete: `${root}/${entry(bob, ann)}` }), 200);
  assert.equal(await commit(bob, set(entry(ann, bob), { ...profile("bob"), requestId: id })), 403);

  // Requests crossing in the post: the second acceptance overwrites the first friendship.
  assert.equal(await commit(ann, request(`a_${id}`, ann, bob)), 200);
  assert.equal(await commit(bob, request(`b_${id}`, bob, ann)), 200);
  assert.equal(await commit(bob, ...accept(`a_${id}`, ann, bob)), 200);
  assert.equal(await commit(ann, ...accept(`b_${id}`, bob, ann)), 200);
});

// ---------------------------------------------------------------------------
// Quick Play matchmaking
// ---------------------------------------------------------------------------

const ADMIN = { "Content-Type": "application/json", Authorization: "Bearer owner" };

/** Closes every lobby left by earlier tests, so a test starts with an empty queue. */
async function emptyQueue() {
  const { documents = [] } = await (await fetch(`${FIRESTORE}/lobbies?pageSize=300`, { headers: ADMIN })).json();
  await Promise.all(documents.map(({ name }) => patchLobby(name.split("/").at(-1), { status: { stringValue: "cancelled" } })));
}

async function patchLobby(id, fields) {
  const mask = Object.keys(fields).map((f) => `updateMask.fieldPaths=${f}`).join("&");
  const res = await fetch(`${FIRESTORE}/lobbies/${id}?${mask}`, {
    method: "PATCH", headers: ADMIN, body: JSON.stringify({ fields }),
  });
  assert.equal(res.status, 200);
}

for (const [size, crowd] of [[2, 2], [3, 2], [4, 2], [4, 4], [2, 5], [4, 6], [4, 13]]) {
  test(`${crowd} people tapping Quick Play for ${size} at once share as few rooms as possible`, async () => {
    await emptyQueue();
    const people = await Promise.all(Array.from({ length: crowd }, signUp));
    const started = Date.now();
    const joined = await Promise.all(people.map((p) => call(p, "joinQueue", { maxPlayers: size })));
    const took = Date.now() - started;
    const ids = [...new Set(joined.map((j) => j.lobbyId))];
    assert.equal(ids.length, Math.ceil(crowd / size));
    const rooms = await Promise.all(ids.map(readLobby));
    assert.ok(rooms.every((room) => room.players.length <= size), "a room is overfilled");
    assert.deepEqual(rooms.flatMap((room) => room.players).sort(), people.map((p) => p.uid).sort());
    people.forEach((p, i) => assert.ok(rooms[ids.indexOf(joined[i].lobbyId)].players.includes(p.uid)));
    assert.equal(rooms.filter((room) => room.status === "full").length, Math.floor(crowd / size));
    // Calls that collide instead of taking turns need 17 s or more for the biggest crowd.
    // Taking turns needs 1 s, or 4 s on a slow CI machine.
    if (crowd === 13) assert.ok(took < 10_000, `took ${took} ms`);
  });
}

test("Quick Play works when a server died holding the turn", async () => {
  await emptyQueue();
  await fetch(rtdbUrl("matchmakingTurn"), {
    method: "PUT", headers: ADMIN, body: JSON.stringify({ id: "dead", until: Date.now() + 60_000 }),
  });
  const people = await Promise.all([signUp(), signUp()]);
  const joined = await Promise.all(people.map((p) => call(p, "joinQueue", { maxPlayers: 3 })));
  assert.equal(joined[0].lobbyId, joined[1].lobbyId);
  await fetch(rtdbUrl("matchmakingTurn"), { method: "DELETE", headers: ADMIN });
});

test("simultaneous Quick Play for different sizes stays apart", async () => {
  await emptyQueue();
  const people = await Promise.all(Array.from({ length: 6 }, signUp));
  const joined = await Promise.all(people.map((p, i) => call(p, "joinQueue", { maxPlayers: 2 + (i % 3) })));
  assert.equal(new Set(joined.map((j) => j.lobbyId)).size, 3);
  for (const [i, { lobbyId }] of joined.entries()) {
    assert.equal((await readLobby(lobbyId)).maxPlayers, 2 + (i % 3));
  }
});

test("Quick Play gives a returning player their seat back, even in a full lobby", async () => {
  await emptyQueue();
  const [a, b] = await Promise.all([signUp(), signUp()]);
  const { lobbyId } = await call(a, "joinQueue", { maxPlayers: 2 });
  assert.equal((await call(b, "joinQueue", { maxPlayers: 2 })).lobbyId, lobbyId);
  assert.equal((await call(a, "joinQueue", { maxPlayers: 2 })).lobbyId, lobbyId);
  assert.equal((await readLobby(lobbyId)).players.length, 2);
});

test("Quick Play doesn't send anyone to a lobby that should have started long ago", async () => {
  await emptyQueue();
  const [a, b] = await Promise.all([signUp(), signUp()]);
  const { lobbyId } = await call(a, "joinQueue", { maxPlayers: 2 });
  await patchLobby(lobbyId, { lastJoinedAt: { integerValue: String(Date.now() - 181_000) } });
  assert.notEqual((await call(b, "joinQueue", { maxPlayers: 2 })).lobbyId, lobbyId);
  // Its player isn't taken for a ghost, though, and still has the seat.
  assert.deepEqual((await readLobby(lobbyId)).players, [a.uid]);
  assert.equal((await call(a, "joinQueue", { maxPlayers: 2 })).lobbyId, lobbyId);
});

// ---------------------------------------------------------------------------
// Ghost players. `now` marks an app that reports presence (1.2 and later).
// ---------------------------------------------------------------------------

const now = { reportsPresence: true };

/** Pretends a player was last heard from this long ago. */
async function silentFor(player, seconds) {
  const url = rtdbUrl(`presence/${player.uid}`);
  const record = await (await fetch(url, { headers: ADMIN })).json();
  assert.ok(record, "no presence was recorded");
  await fetch(url, {
    method: "PUT", headers: ADMIN,
    body: JSON.stringify({ ...record, seenAt: Date.now() - seconds * 1000 }),
  });
}

/** A private lobby. Each entry of `apps` is that player's extra request data: `now` or {}. */
async function lobbyOf(apps, maxPlayers = apps.length) {
  const players = await Promise.all(apps.map(signUp));
  const { lobbyId, inviteCode } = await call(players[0], "createLobby", { maxPlayers, ...apps[0] });
  for (const [i, p] of players.entries()) if (i > 0) await call(p, "joinWithCode", { inviteCode, ...apps[i] });
  return { players, lobbyId, inviteCode };
}

test("a ghost who wasn't ready loses the seat when someone joins", async () => {
  await emptyQueue();
  const [ghost, waiting, late] = await Promise.all([signUp(), signUp(), signUp()]);
  const { lobbyId } = await call(ghost, "joinQueue", { maxPlayers: 3, ...now });
  await call(waiting, "joinQueue", { maxPlayers: 3 });
  await silentFor(ghost, 31);
  assert.equal((await call(late, "joinQueue", { maxPlayers: 3 })).lobbyId, lobbyId);
  const lobby = await readLobby(lobbyId);
  assert.deepEqual(lobby.players, [waiting.uid, late.uid]);
  assert.equal(lobby.hostUid, waiting.uid);
  assert.equal(lobby.status, "waiting");
});

test("a full private lobby with a ghost still lets a friend in", async () => {
  const { players: [host, ghost], lobbyId, inviteCode } = await lobbyOf([{}, now]);
  const friend = await signUp();
  await assert.rejects(call(friend, "joinWithCode", { inviteCode }), { status: "NOT_FOUND" });
  await silentFor(ghost, 31);
  await call(friend, "joinWithCode", { inviteCode });
  assert.deepEqual((await readLobby(lobbyId)).players, [host.uid, friend.uid]);
});

test("a ghost who was ready is dropped when the last player readies, not dealt in", async () => {
  const { players: [a, b, ghost], lobbyId } = await lobbyOf([{}, {}, now]);
  await call(ghost, "setReady", { lobbyId, ...now });
  await call(a, "setReady", { lobbyId });
  await silentFor(ghost, 31);
  await call(b, "setReady", { lobbyId });
  const lobby = await readLobby(lobbyId);
  assert.equal(lobby.status, "waiting");
  assert.deepEqual(lobby.players, [a.uid, b.uid]);
  assert.equal(await readGame(lobbyId), null);
});

test("someone who vanished only seconds ago isn't dealt in either", async () => {
  const { players: [alive, ghost], lobbyId } = await lobbyOf([now, now]);
  await call(ghost, "setReady", { lobbyId, ...now });
  await call(alive, "setReady", { lobbyId, ...now });
  await call(alive, "keepSeat", { lobbyId });
  assert.equal(await readGame(lobbyId), null, "dealt without hearing from everyone");
  assert.equal((await readLobby(lobbyId)).players.length, 2, "evicted too early");
  await silentFor(ghost, 31);
  assert.deepEqual(await call(alive, "keepSeat", { lobbyId }), { seated: true });
  assert.deepEqual((await readLobby(lobbyId)).players, [alive.uid]);
  assert.deepEqual(await call(ghost, "keepSeat", { lobbyId }), { seated: false });
});

test("a match between reporting apps starts once everyone has confirmed", async () => {
  const { players, lobbyId } = await lobbyOf([now, now, now, now]);
  await Promise.all(players.map((p) => call(p, "setReady", { lobbyId, ...now })));
  await Promise.all(players.map((p) => call(p, "keepSeat", { lobbyId })));
  assert.equal((await readLobby(lobbyId)).status, "in_progress");
  assertFinished(await playToEnd(lobbyId, players), 4);
});

test("filling with bots replaces a ghost, and a player who doesn't confirm", async () => {
  await emptyQueue();
  const [alive, gone, silent] = await Promise.all([signUp(), signUp(), signUp()]);
  const { lobbyId } = await call(alive, "joinQueue", { maxPlayers: 4 });
  await call(gone, "joinQueue", { maxPlayers: 4, ...now });
  await call(silent, "joinQueue", { maxPlayers: 4, ...now });
  await silentFor(gone, 31);
  await silentFor(silent, 16);
  await call(alive, "fillWithBots", { lobbyId });
  assert.equal(await readGame(lobbyId), null);
  let lobby = await readLobby(lobbyId);
  assert.equal(lobby.players.length, 4);
  assert.ok(!lobby.players.includes(gone.uid) && lobby.players.includes(silent.uid));

  await silentFor(silent, 31);
  await call(alive, "fillWithBots", { lobbyId });
  lobby = await readLobby(lobbyId);
  assert.equal(lobby.status, "in_progress");
  assert.equal(lobby.players.length, 4);
  assert.ok(!lobby.players.includes(silent.uid));
  assertFinished(await playToEnd(lobbyId, [alive]), 4);
});

test("a player leaving while a match with bots waits to start doesn't stop it", async () => {
  const { players: [alive, slow], lobbyId } = await lobbyOf([{}, now], 4);
  await call(alive, "fillWithBots", { lobbyId });
  assert.equal(await readGame(lobbyId), null);
  await call(slow, "leaveLobby", { lobbyId });
  const lobby = await readLobby(lobbyId);
  assert.equal(lobby.status, "in_progress");
  assert.equal(lobby.players.length, 4);
  assert.ok(!lobby.players.includes(slow.uid));
});

test("a brief dropout keeps the seat", async () => {
  const { players: [a, b], lobbyId } = await lobbyOf([now, now], 3);
  await silentFor(b, 25);
  await call(a, "keepSeat", { lobbyId });
  assert.deepEqual(await call(b, "keepSeat", { lobbyId }), { seated: true });
  await silentFor(a, 25);
  await call(b, "setReady", { lobbyId, ...now });
  assert.deepEqual((await readLobby(lobbyId)).players, [a.uid, b.uid]);
});

test("a host alone in a private room keeps it while away", async () => {
  const { players: [host], lobbyId } = await lobbyOf([now], 2);
  await silentFor(host, 120);
  assert.deepEqual(await call(host, "keepSeat", { lobbyId }), { seated: true });
  assert.deepEqual((await readLobby(lobbyId)).players, [host.uid]);
});

test("rejoining clears an old absence, also from an app that doesn't report", async () => {
  for (const app of [now, {}]) {
    const { players: [a, b], lobbyId, inviteCode } = await lobbyOf([{}, now], 3);
    await silentFor(b, 60);
    await call(b, "joinWithCode", { inviteCode, ...app });
    await call(a, "setReady", { lobbyId });
    assert.deepEqual((await readLobby(lobbyId)).players, [a.uid, b.uid]);
  }
});

test("apps that don't report presence are never taken for ghosts", async () => {
  const { players, lobbyId } = await lobbyOf([{}, {}]);
  for (const p of players) {
    assert.equal(await (await fetch(rtdbUrl(`presence/${p.uid}`), { headers: ADMIN })).json(), null);
  }
  await call(players[0], "setReady", { lobbyId });
  await patchLobby(lobbyId, { createdAt: { timestampValue: new Date(Date.now() - 500_000).toISOString() } });
  await call(players[1], "setReady", { lobbyId });
  // Dealt within that same call, exactly as before.
  assert.equal((await readLobby(lobbyId)).status, "in_progress");
});

test("the sweep frees a ghost's seat when nobody else is asking", { timeout: 90_000 }, async () => {
  await emptyQueue();
  assert.ok(process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_DATABASE_EMULATOR_HOST);
  const { players: [a, ghost], lobbyId } = await lobbyOf([{}, now]);
  await silentFor(ghost, 20);
  // The emulator doesn't run scheduled functions. In a process of its own, because the
  // Admin SDK's open connections would keep this one from ever exiting.
  const sweep = promisify(execFile)(process.execPath, [
    "-e", "require('./lib').sweepStaleLobbies.run({}).then(() => process.exit())",
  ]);
  await sleep(5000);
  assert.equal((await readLobby(lobbyId)).players.length, 2, "evicted too early");
  await sweep;
  const lobby = await readLobby(lobbyId);
  assert.deepEqual(lobby.players, [a.uid]);
  assert.equal(lobby.status, "waiting");
});

test("nobody can read or write presence directly", async () => {
  const me = await signUp();
  await call(me, "createLobby", { maxPlayers: 2, ...now });
  const path = `presence/${me.uid}`;
  assert.equal((await readAs(me, path)).status, 401);
  const res = await fetch(rtdbUrl(path, `&auth=${me.token}`), { method: "PUT", body: JSON.stringify({ seenAt: 1 }) });
  assert.equal(res.status, 401);
});
