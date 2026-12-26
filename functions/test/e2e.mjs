// End-to-end test of the multiplayer backend against the local emulators.
//
//   cd functions && npm run test:e2e
//
// Plays real matches over HTTP exactly as the app does: sign up, lobby, ready, moves.
import assert from "node:assert/strict";
import { test } from "node:test";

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
