import { onSchedule } from "firebase-functions/v2/scheduler";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { getDatabase, ServerValue } from "firebase-admin/database";

// Lobbies waiting/full for over 10 minutes are considered abandoned.
// Must be well above the bot-autofill delay (1m50s–2m30s) so the sweep
// never races the autofill timer or evicts a lobby where players are still
// getting ready.
const LOBBY_TIMEOUT_MS = 10 * 60 * 1000; // 10 minutes

// Games idle for over 2 minutes (no moves written) are abandoned.
const GAME_TIMEOUT_MS = 2 * 60 * 1000; // 2 minutes

// ---------------------------------------------------------------------------
// sweepStaleLobbies — cancel lobbies stuck in waiting/full for over 10 minutes
// ---------------------------------------------------------------------------
export const sweepStaleLobbies = onSchedule("every 1 minutes", async () => {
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
});

// ---------------------------------------------------------------------------
// sweepStaleGames — abandon in-progress games idle for over 2 minutes
// ---------------------------------------------------------------------------
export const sweepStaleGames = onSchedule("every 1 minutes", async () => {
  const cutoff = Date.now() - GAME_TIMEOUT_MS;
  const rtdb = getDatabase();

  const snap = await rtdb
    .ref("/games")
    .orderByChild("updatedAt")
    .endAt(cutoff)
    .once("value");

  if (!snap.exists()) return;

  const updates: Record<string, unknown> = {};
  snap.forEach((child) => {
    const game = child.val();
    if (game.status === "in_progress") {
      const key = child.key!;
      updates[`/games/${key}/status`] = "abandoned";
      updates[`/games/${key}/phase`] = "abandoned";
      updates[`/games/${key}/abandonedBy`] = "Timeout";
      updates[`/games/${key}/updatedAt`] = ServerValue.TIMESTAMP;
    }
  });

  if (Object.keys(updates).length > 0) {
    await rtdb.ref().update(updates);
  }
});
