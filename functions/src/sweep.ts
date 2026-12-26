import { onSchedule } from "firebase-functions/v2/scheduler";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { getDatabase } from "firebase-admin/database";
import type { Reference } from "firebase-admin/database";
import { endGameEarly, startGame } from "./game";
import { isOpen, readLastSeen, settleLobby } from "./seats";
import type { Lobby } from "./types";

// Lobbies waiting/full for over 10 minutes are considered abandoned.
// Must be well above the bot-autofill delay (1m50s–2m30s) so the sweep
// never races the autofill timer or evicts a lobby where players are still
// getting ready.
const LOBBY_TIMEOUT_MS = 10 * 60 * 1000; // 10 minutes

// Games idle for over 2 minutes (no moves written) are abandoned.
const GAME_TIMEOUT_MS = 2 * 60 * 1000; // 2 minutes

// ---------------------------------------------------------------------------
// sweepStaleLobbies — cancel lobbies stuck in waiting/full for over 10 minutes, and free
// the seats of players who vanished from the others
//
// Waiting players' own keepSeat calls normally free those seats. This covers rooms where
// nobody else makes them. A schedule can't run more than once a minute, so while there
// are such rooms it looks again within the minute.
// ---------------------------------------------------------------------------
const SEAT_CHECKS_PER_RUN = 3;
const SEAT_CHECK_INTERVAL_MS = 20 * 1000;

export const sweepStaleLobbies = onSchedule(
  { schedule: "every 1 minutes", timeoutSeconds: 120 },
  async () => {
    await cancelOldLobbies();
    for (let check = 1; (await freeVacatedSeats()) && check < SEAT_CHECKS_PER_RUN; check++) {
      await new Promise((resolve) => setTimeout(resolve, SEAT_CHECK_INTERVAL_MS));
    }
  }
);

/** Returns whether any open lobby has a player who could turn out to be gone. */
async function freeVacatedSeats(): Promise<boolean> {
  const db = getFirestore();
  const open = await db.collection("lobbies").where("status", "in", ["waiting", "full"]).get();
  const watched = await Promise.all(
    open.docs.map(async (doc) => {
      const { players } = doc.data() as Lobby;
      // Nobody to free the seat for.
      if (players.length < 2) return false;
      if ((await readLastSeen(doc.id, players)).size === 0) return false;
      try {
        const ready = await db.runTransaction(async (tx) => {
          const lobby = (await tx.get(doc.ref)).data() as Lobby | undefined;
          return lobby && isOpen(lobby) ? settleLobby(tx, doc.ref, lobby) : null;
        });
        if (ready) await startGame(doc.ref, ready);
      } catch (error) {
        // One bad lobby must not keep the others from being checked.
        console.error(`Checking lobby ${doc.id} failed`, error);
      }
      return true;
    })
  );
  return watched.includes(true);
}

async function cancelOldLobbies(): Promise<void> {
  const db = getFirestore();
  const cutoff = Timestamp.fromMillis(Date.now() - LOBBY_TIMEOUT_MS);

  // Two separate queries to avoid needing an `in` + range composite index.
  const [waitingSnap, fullSnap] = await Promise.all([
    db.collection("lobbies").where("status", "==", "waiting").where("createdAt", "<", cutoff).get(),
    db.collection("lobbies").where("status", "==", "full").where("createdAt", "<", cutoff).get(),
  ]);

  const docs = [...waitingSnap.docs, ...fullSnap.docs];
  if (docs.length === 0) return;

  const batch = db.batch();
  for (const doc of docs) {
    batch.update(doc.ref, { status: "cancelled" });
  }
  await batch.commit();
}

// ---------------------------------------------------------------------------
// sweepStaleGames — abandon in-progress games idle for over 2 minutes
// ---------------------------------------------------------------------------
export const sweepStaleGames = onSchedule("every 1 minutes", async () => {
  const cutoff = Date.now() - GAME_TIMEOUT_MS;
  const rtdb = getDatabase();

  // Only live games: ordering by updatedAt here would re-download every finished game
  // ever played, once a minute, and RTDB egress is billed.
  const snap = await rtdb
    .ref("/games")
    .orderByChild("public/status")
    .equalTo("in_progress")
    .once("value");

  const stale: Reference[] = [];
  snap.forEach((child) => {
    if (child.child("public/updatedAt").val() <= cutoff) stale.push(child.ref);
  });
  // Re-checked inside the write, in case a move arrived since the query.
  await Promise.all(
    stale.map((ref) => endGameEarly(ref, "Timeout", (game) => game.updatedAt <= cutoff))
  );
});

// ---------------------------------------------------------------------------
// purgeOldGames — delete games (and their emotes) and presence untouched for a day
//
// Match state is throwaway: players' results are saved to their own profile when the
// game ends. Games stored before hands were private have no public/updatedAt; they sort
// first and are cleared too. Runs in small pages so a large backlog drains gradually.
// ---------------------------------------------------------------------------
const GAME_RETENTION_MS = 24 * 60 * 60 * 1000; // 1 day
const PURGE_PAGE_SIZE = 200;

export const purgeOldGames = onSchedule("every 60 minutes", async () => {
  const rtdb = getDatabase();
  const cutoff = Date.now() - GAME_RETENTION_MS;
  const oldest = (path: string, child: string) =>
    rtdb.ref(path).orderByChild(child).endAt(cutoff).limitToFirst(PURGE_PAGE_SIZE).once("value");
  const [games, presence] = await Promise.all([
    oldest("/games", "public/updatedAt"),
    oldest("/presence", "seenAt"),
  ]);

  const updates: Record<string, null> = {};
  presence.forEach((child) => {
    updates[`/presence/${child.key}`] = null;
  });
  games.forEach((child) => {
    updates[`/games/${child.key}`] = null;
    updates[`/emotes/${child.key}`] = null;
  });
  if (Object.keys(updates).length > 0) {
    await rtdb.ref().update(updates);
  }
});
