import { onSchedule } from "firebase-functions/v2/scheduler";
import { getFirestore, Timestamp } from "firebase-admin/firestore";
import { getDatabase, ServerValue } from "firebase-admin/database";

const TIMEOUT_MS = 2 * 60 * 1000; // 2 minutes

// ---------------------------------------------------------------------------
// sweepStaleLobbies — cancel lobbies stuck in waiting/full for over 2 minutes
// ---------------------------------------------------------------------------
export const sweepStaleLobbies = onSchedule("every 1 minutes", async () => {
  const db = getFirestore();
  const cutoff = Timestamp.fromMillis(Date.now() - TIMEOUT_MS);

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
  const cutoff = Date.now() - TIMEOUT_MS;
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
