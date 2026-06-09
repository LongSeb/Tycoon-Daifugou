import * as admin from "firebase-admin";
admin.initializeApp({
  projectId: "tycooniosgame",
  databaseURL: "https://tycooniosgame-default-rtdb.firebaseio.com",
});

export { createLobby, joinWithCode, joinQueue, setReady, leaveLobby } from "./lobbies";
export { submitAction, abandonGame } from "./game";
export { fillWithBots, handleBotTurn } from "./bots";
export { sweepStaleLobbies, sweepStaleGames } from "./sweep";
export { onFriendRequestCreated, onLobbyInviteCreated } from "./notifications";