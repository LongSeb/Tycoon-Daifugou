import * as admin from "firebase-admin";
import { onDocumentCreated } from "firebase-functions/v2/firestore";
import { getFirestore, FieldValue } from "firebase-admin/firestore";
import * as logger from "firebase-functions/logger";

const db = getFirestore();

async function sendToUser(
  uid: string,
  title: string,
  body: string,
  data?: Record<string, string>
): Promise<void> {
  const playerDoc = await db.collection("players").doc(uid).get();
  const fcmToken = playerDoc.get("fcmToken") as string | undefined;
  if (!fcmToken) return;

  logger.info("Sending FCM to", { uid, fcmToken: fcmToken.slice(0, 10) + "…" });

  try {
    const result = await admin.messaging().send({
      token: fcmToken,
      notification: { title, body },
      data,
      apns: {
        payload: {
          aps: { sound: "default" },
        },
      },
    });
    logger.info("FCM sent", { uid, result });
  } catch (err: unknown) {
    logger.error("FCM send failed", { uid, err });
    const code = (err as { code?: string })?.code;
    if (
      code === "messaging/registration-token-not-registered" ||
      code === "messaging/invalid-registration-token"
    ) {
      await db.collection("players").doc(uid).update({ fcmToken: FieldValue.delete() });
    }
  }
}

// ---------------------------------------------------------------------------
// onFriendRequestCreated — notify recipient of a new friend request
// ---------------------------------------------------------------------------
export const onFriendRequestCreated = onDocumentCreated(
  "friendRequests/{requestId}",
  async (event) => {
    const data = event.data?.data();
    if (!data) return;
    const { toUid, fromUsername } = data as { toUid?: string; fromUsername?: string };
    if (!toUid || !fromUsername) return;
    await sendToUser(
      toUid,
      "Friend Request",
      `${fromUsername} wants to be your friend`,
      { type: "friendRequest", requestId: event.params.requestId }
    );
  }
);

// ---------------------------------------------------------------------------
// onLobbyInviteCreated — notify recipient of a lobby invite
// ---------------------------------------------------------------------------
export const onLobbyInviteCreated = onDocumentCreated(
  "players/{uid}/lobbyInvites/{inviteId}",
  async (event) => {
    const uid = event.params.uid;
    const data = event.data?.data();
    if (!data) return;
    const { fromUsername, inviteCode } = data as {
      fromUsername?: string;
      inviteCode?: string;
    };
    if (!fromUsername || !inviteCode) return;
    await sendToUser(
      uid,
      "Lobby Invite",
      `${fromUsername} invited you to their lobby`,
      { type: "lobbyInvite", inviteCode }
    );
  }
);
