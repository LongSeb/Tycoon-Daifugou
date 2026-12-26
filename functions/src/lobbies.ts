import { randomUUID } from "node:crypto";
import { onCall, HttpsError } from "firebase-functions/v2/https";
import { getDatabase } from "firebase-admin/database";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import type { Lobby, LobbyPlayer } from "./types";
import { startGame } from "./game";
import { forgetSeen, isOpen, markSeen, reportSeen, settleLobby, takeSeat } from "./seats";

// ---------------------------------------------------------------------------
// createLobby — host a private match and receive an invite code
// ---------------------------------------------------------------------------
export const createLobby = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  requireCurrentApp(request.data);
  const uid = request.auth.uid;
  const me = await loadLobbyPlayer(uid, request.data);
  const inviteCode = generateCode();

  const lobby: Lobby = {
    status: "waiting",
    matchType: "private",
    inviteCode,
    hostUid: uid,
    players: [me],
    maxPlayers: parseMaxPlayers(request.data.maxPlayers),
    createdAt: FieldValue.serverTimestamp() as FirebaseFirestore.Timestamp,
    settings: request.data.settings ?? {},
    lastJoinedAt: Date.now(),
  };

  const ref = getFirestore().collection("lobbies").doc();
  await ref.set(lobby);
  await reportSeen(uid, ref.id, request.data);
  return { lobbyId: ref.id, inviteCode };
});

// ---------------------------------------------------------------------------
// joinWithCode — join a private lobby using its invite code
// ---------------------------------------------------------------------------
export const joinWithCode = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  requireCurrentApp(request.data);
  const uid = request.auth.uid;
  const me = await loadLobbyPlayer(uid, request.data);
  const { inviteCode } = request.data as { inviteCode: string };

  if (!inviteCode || typeof inviteCode !== "string") {
    throw new HttpsError("invalid-argument", "inviteCode is required");
  }

  // Full lobbies too: one of the seats may belong to someone who is gone.
  const snap = await getFirestore()
    .collection("lobbies")
    .where("inviteCode", "==", inviteCode.trim().toUpperCase())
    .where("status", "in", ["waiting", "full"])
    .limit(1)
    .get();

  if (snap.empty) {
    throw new HttpsError("not-found", "Lobby not found or no longer open");
  }

  const lobbyRef = snap.docs[0].ref;
  await forgetSeen(uid);
  const joined = await getFirestore().runTransaction(async (tx) => {
    const lobby = (await tx.get(lobbyRef)).data() as Lobby | undefined;
    return lobby ? takeSeat(tx, lobbyRef, lobby, me) : false;
  });
  if (!joined) {
    throw new HttpsError("not-found", "Lobby is full or no longer open");
  }
  await reportSeen(uid, lobbyRef.id, request.data);
  return { lobbyId: lobbyRef.id };
});

// ---------------------------------------------------------------------------
// joinQueue — random matchmaking (joins an open lobby or creates a new one)
// ---------------------------------------------------------------------------

// Quick Play apps start their match with bots at most 2m30s after joining (plus retries),
// so a lobby nobody has joined for this long is one whose players are away. They keep
// their seats, but nobody new is sent there.
const QUEUE_STALE_MS = 3 * 60 * 1000;
const QUEUE_CANDIDATES = 50;
const TURN_MS = 3000;
const QUEUE_MAX_ATTEMPTS = 20;

/**
 * Runs `work` when no other call is running theirs, on any server.
 *
 * This only saves time. Firestore transactions that collide are retried after a second or
 * more, and whoever tapped Quick Play is looking at a spinner. So nobody waits long for a
 * turn: if a server died holding it, the transaction alone still keeps things correct.
 */
async function inTurn<T>(work: () => Promise<T>): Promise<T> {
  const ref = getDatabase().ref("/matchmakingTurn");
  const id = randomUUID();
  const deadline = Date.now() + TURN_MS;
  const takeTurn = async () =>
    (
      await ref.transaction((turn: { id: string; until: number } | null) =>
        turn && turn.until > Date.now() ? undefined : { id, until: Date.now() + TURN_MS }
      )
    ).committed;
  while (!(await takeTurn()) && Date.now() < deadline) {
    await new Promise((resolve) => setTimeout(resolve, 30 + Math.random() * 40));
  }
  try {
    return await work();
  } finally {
    // The first run sees an empty cache, not the stored value; null makes it look again.
    await ref.transaction((turn) => (turn === null || turn.id === id ? null : undefined));
  }
}

export const joinQueue = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  requireCurrentApp(request.data);
  const uid = request.auth.uid;
  const me = await loadLobbyPlayer(uid, request.data);
  const maxPlayers = parseMaxPlayers(request.data.maxPlayers);
  await forgetSeen(uid);

  const db = getFirestore();
  const lobbies = db.collection("lobbies");
  const queue = lobbies.where("matchType", "==", "random").where("maxPlayers", "==", maxPlayers);
  const isMine = (doc: FirebaseFirestore.DocumentSnapshot) =>
    (doc.data() as Lobby).players.some((p) => p.uid === uid);

  // Someone who still has a seat gets it back, even in a full lobby. A second seat
  // elsewhere would leave the first one to a player who never shows up.
  const seated = (await queue.where("status", "in", ["waiting", "full"]).get()).docs.find(isMine);

  // Everyone looking for a room of this size reads and writes the same document, so these
  // transactions happen one after another. Otherwise players who arrive together all find
  // nothing open and each get a room of their own.
  const turnRef = db.collection("matchmaking").doc(`random_${maxPlayers}`);

  const findSeat = () => db.runTransaction(
    async (tx) => {
      if (seated) {
        const lobby = (await tx.get(seated.ref)).data() as Lobby | undefined;
        if (lobby?.players.some((p) => p.uid === uid) && (await takeSeat(tx, seated.ref, lobby, me))) {
          return seated.id;
        }
      }

      await tx.get(turnRef);
      const open = await tx.get(queue.where("status", "==", "waiting").limit(QUEUE_CANDIDATES));
      tx.set(turnRef, { updatedAt: FieldValue.serverTimestamp() });

      const cutoff = Date.now() - QUEUE_STALE_MS;
      const candidates = [...open.docs].sort((a, b) => Number(isMine(b)) - Number(isMine(a)));
      for (const doc of candidates) {
        const lobby = doc.data() as Lobby;
        const lastJoinedAt = lobby.lastJoinedAt ?? lobby.createdAt.toMillis();
        if (!isMine(doc) && lastJoinedAt < cutoff) continue;
        if (await takeSeat(tx, doc.ref, lobby, me)) return doc.id;
      }

      const lobby: Lobby = {
        status: "waiting",
        matchType: "random",
        inviteCode: null,
        hostUid: uid,
        players: [me],
        maxPlayers,
        createdAt: FieldValue.serverTimestamp() as FirebaseFirestore.Timestamp,
        settings: {},
        lastJoinedAt: Date.now(),
      };
      const lobbyRef = lobbies.doc();
      tx.set(lobbyRef, lobby);
      return lobbyRef.id;
    },
    { maxAttempts: QUEUE_MAX_ATTEMPTS }
  );
  const lobbyId = await inTurn(findSeat);

  await reportSeen(uid, lobbyId, request.data);
  return { lobbyId };
});

// ---------------------------------------------------------------------------
// setReady — player confirms they're ready; game starts when all players ready
// ---------------------------------------------------------------------------
export const setReady = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  const uid = request.auth.uid;
  const { lobbyId } = request.data as { lobbyId: string };

  if (!lobbyId) {
    throw new HttpsError("invalid-argument", "lobbyId is required");
  }

  const lobbyRef = getFirestore().collection("lobbies").doc(lobbyId);

  await reportSeen(uid, lobbyId, request.data);

  // Use a transaction so concurrent ready-taps from two players don't race.
  // Without a transaction both reads can see the other player as ready=false,
  // neither computes allReady=true, and the game never starts.
  const ready = await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(lobbyRef);

    if (!doc.exists) {
      throw new HttpsError("not-found", "Lobby not found");
    }

    const lobby = doc.data() as Lobby;

    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }

    if (!isOpen(lobby)) {
      throw new HttpsError(
        "failed-precondition",
        "Lobby is not accepting ready confirmations"
      );
    }

    return settleLobby(tx, lobbyRef, lobby, {
      presentUid: uid,
      change: (players) => players.map((p) => (p.uid === uid ? { ...p, ready: true } : p)),
    });
  });

  // Deal first, announce second: clients open the game as soon as they see "in_progress",
  // so the RTDB state has to exist by then. If dealing fails the lobby stays open for a retry.
  if (ready) await startGame(lobbyRef, ready);

  return { ok: true };
});

// ---------------------------------------------------------------------------
// keepSeat — called every few seconds by an app in the waiting room, and right away when
// the match is about to start. `seated` is false once the seat is gone.
//
// Apps up to 1.1.2 don't call this. They are always taken to be there.
// ---------------------------------------------------------------------------
export const keepSeat = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  const uid = request.auth.uid;
  const lobbyId: unknown = request.data?.lobbyId;

  if (typeof lobbyId !== "string" || !lobbyId || lobbyId.includes("/")) {
    throw new HttpsError("invalid-argument", "lobbyId is required");
  }

  const lobbyRef = getFirestore().collection("lobbies").doc(lobbyId);
  // Before looking at the lobby, so that of two players confirming at once, at least the
  // later one sees both.
  await markSeen(uid, lobbyId);

  const { seated, ready } = await getFirestore().runTransaction(async (tx) => {
    const lobby = (await tx.get(lobbyRef)).data() as Lobby | undefined;
    if (!lobby?.players.some((p) => p.uid === uid)) return { seated: false, ready: null };
    if (!isOpen(lobby)) return { seated: lobby.status === "in_progress", ready: null };
    return { seated: true, ready: await settleLobby(tx, lobbyRef, lobby, { presentUid: uid }) };
  });
  if (ready) await startGame(lobbyRef, ready);

  return { seated };
});

// ---------------------------------------------------------------------------
// leaveLobby — give up a seat; the lobby closes when the last human leaves
// ---------------------------------------------------------------------------
export const leaveLobby = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  const uid = request.auth.uid;
  const { lobbyId } = request.data as { lobbyId: string };

  if (!lobbyId) {
    throw new HttpsError("invalid-argument", "lobbyId is required");
  }

  const lobbyRef = getFirestore().collection("lobbies").doc(lobbyId);

  const ready = await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(lobbyRef);
    if (!doc.exists) throw new HttpsError("not-found", "Lobby not found");

    const lobby = doc.data() as Lobby;
    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }
    // A started (or already closed) lobby must not be reopened; leaving a live game
    // goes through abandonGame.
    if (!isOpen(lobby)) return null;

    if (lobby.players.every((p) => p.isBot || p.uid === uid)) {
      // Last human left — cancel the lobby
      tx.update(lobbyRef, { players: [], status: "cancelled" });
      return null;
    }
    return settleLobby(tx, lobbyRef, lobby, {
      change: (players) => players.filter((p) => p.uid !== uid),
    });
  });

  // Theirs may have been the last confirmation a match with bots was waiting for.
  if (ready) await startGame(lobbyRef, ready);

  return { ok: true };
});

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

// Raise when a change makes older apps unable to play. Version 2: hands became private,
// so apps that don't send a version can't see their own cards.
const PROTOCOL = 2;

function requireCurrentApp(data: { protocol?: unknown } | null): void {
  if (typeof data?.protocol !== "number" || data.protocol < PROTOCOL) {
    throw new HttpsError(
      "failed-precondition",
      "Please update Tycoon from the App Store to play online."
    );
  }
}

/** Builds the caller's lobby entry from the request, falling back to their stored profile. */
async function loadLobbyPlayer(uid: string, data: Record<string, unknown>): Promise<LobbyPlayer> {
  const pd = (await getFirestore().collection("players").doc(uid).get()).data();
  const pick = (value: unknown, stored: unknown): string | undefined => {
    const text = typeof value === "string" ? value : stored;
    return typeof text === "string" && text.length > 0 ? text.slice(0, 40) : undefined;
  };
  const borderID = pick(data.borderID, pd?.equippedBorderID);
  const equippedSkinID = pick(data.equippedSkinID, pd?.equippedSkinID);
  return {
    uid,
    displayName: pick(data.displayName, pd?.username) ?? "Player",
    ready: false,
    emoji: pick(data.emoji, pd?.emoji) ?? "😎",
    title: pick(data.title, pd?.equippedTitleID) ?? "Commoner",
    ...(borderID && { borderID }),
    ...(equippedSkinID && { equippedSkinID }),
  };
}

function parseMaxPlayers(value: unknown): 2 | 3 | 4 {
  const count = value ?? 2;
  if (count !== 2 && count !== 3 && count !== 4) {
    throw new HttpsError("invalid-argument", "maxPlayers must be 2, 3 or 4");
  }
  return count;
}

// Excludes homoglyphs: 0/O, 1/I/L
const CODE_ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";

function generateCode(): string {
  let code = "";
  for (let i = 0; i < 6; i++) {
    code += CODE_ALPHABET[Math.floor(Math.random() * CODE_ALPHABET.length)];
  }
  return code;
}
