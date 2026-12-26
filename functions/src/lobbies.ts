import { onCall, HttpsError } from "firebase-functions/v2/https";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import type { DocumentReference } from "firebase-admin/firestore";
import type { Lobby, LobbyPlayer } from "./types";
import { startGame } from "./game";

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
  };

  const ref = getFirestore().collection("lobbies").doc();
  await ref.set(lobby);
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

  const snap = await getFirestore()
    .collection("lobbies")
    .where("inviteCode", "==", inviteCode.trim().toUpperCase())
    .where("status", "==", "waiting")
    .limit(1)
    .get();

  if (snap.empty) {
    throw new HttpsError("not-found", "Lobby not found or no longer open");
  }

  const lobbyRef = snap.docs[0].ref;
  if (!(await tryJoin(lobbyRef, me))) {
    throw new HttpsError("not-found", "Lobby is full or no longer open");
  }
  return { lobbyId: lobbyRef.id };
});

// ---------------------------------------------------------------------------
// joinQueue — random matchmaking (joins an open lobby or creates a new one)
// ---------------------------------------------------------------------------
export const joinQueue = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  requireCurrentApp(request.data);
  const uid = request.auth.uid;
  const me = await loadLobbyPlayer(uid, request.data);
  const maxPlayers = parseMaxPlayers(request.data.maxPlayers);

  const snap = await getFirestore()
    .collection("lobbies")
    .where("matchType", "==", "random")
    .where("status", "==", "waiting")
    .where("maxPlayers", "==", maxPlayers)
    .limit(10)
    .get();

  // Prefer a lobby we're already queued in, then take the first one with a free seat.
  const candidates = [...snap.docs].sort((a, b) => {
    const isMine = (doc: typeof a) => (doc.data() as Lobby).players.some((p) => p.uid === uid);
    return Number(isMine(b)) - Number(isMine(a));
  });
  for (const doc of candidates) {
    if (await tryJoin(doc.ref, me)) return { lobbyId: doc.ref.id };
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
  };
  const lobbyRef = getFirestore().collection("lobbies").doc();
  await lobbyRef.set(lobby);
  return { lobbyId: lobbyRef.id };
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

  // Use a transaction so concurrent ready-taps from two players don't race.
  // Without a transaction both reads can see the other player as ready=false,
  // neither computes allReady=true, and the game never starts.
  let readyLobby: Lobby | null = null;

  await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(lobbyRef);

    if (!doc.exists) {
      throw new HttpsError("not-found", "Lobby not found");
    }

    const lobby = doc.data() as Lobby;

    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }

    if (lobby.status !== "waiting" && lobby.status !== "full") {
      throw new HttpsError(
        "failed-precondition",
        "Lobby is not accepting ready confirmations"
      );
    }

    const updatedPlayers = lobby.players.map((p) =>
      p.uid === uid ? { ...p, ready: true } : p
    );

    const lobbyFull = updatedPlayers.length >= lobby.maxPlayers;
    const allReady = lobbyFull && updatedPlayers.every((p) => p.ready);

    tx.update(lobbyRef, { players: updatedPlayers });
    // Assigned on every attempt: Firestore may re-run this callback on contention.
    readyLobby = allReady ? { ...lobby, players: updatedPlayers } : null;
  });

  // Deal first, announce second: clients open the game as soon as they see "in_progress",
  // so the RTDB state has to exist by then. If dealing fails the lobby stays open for a retry.
  if (readyLobby) {
    await startGame(lobbyRef, readyLobby);
  }

  return { ok: true };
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

  await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(lobbyRef);
    if (!doc.exists) throw new HttpsError("not-found", "Lobby not found");

    const lobby = doc.data() as Lobby;
    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }
    // A started (or already closed) lobby must not be reopened; leaving a live game
    // goes through abandonGame.
    if (lobby.status !== "waiting" && lobby.status !== "full") return;

    const remaining = lobby.players.filter((p) => p.uid !== uid);
    const nextHost = remaining.find((p) => !p.isBot);

    if (!nextHost) {
      // Last human left — cancel the lobby
      tx.update(lobbyRef, { players: [], status: "cancelled" });
    } else {
      tx.update(lobbyRef, {
        players: remaining,
        status: "waiting",
        hostUid: lobby.hostUid === uid ? nextHost.uid : lobby.hostUid,
      });
    }
  });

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

/**
 * Takes a seat in an open lobby. Transactional so two simultaneous joins can't overwrite
 * each other or overfill the lobby. Returns false if it's no longer joinable.
 */
async function tryJoin(ref: DocumentReference, me: LobbyPlayer): Promise<boolean> {
  return getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    if (!doc.exists) return false;
    const lobby = doc.data() as Lobby;

    if (lobby.status !== "waiting" && lobby.status !== "full") return false;
    if (lobby.players.some((p) => p.uid === me.uid)) return true;
    if (lobby.status === "full" || lobby.players.length >= lobby.maxPlayers) return false;

    const players = [...lobby.players, me];
    tx.update(ref, { players, status: players.length >= lobby.maxPlayers ? "full" : "waiting" });
    return true;
  });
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
