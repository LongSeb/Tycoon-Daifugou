import { onCall, HttpsError } from "firebase-functions/v2/https";
import { onValueWritten } from "firebase-functions/v2/database";
import { getFirestore } from "firebase-admin/firestore";
import { getDatabase, ServerValue } from "firebase-admin/database";
import type { CardString, GameAction, Lobby, LobbyPlayer, RTDBGameState } from "./types";
import { initializeGame, applyPass, applyPlay, cardRankStr, cardStrength, effectiveStrength } from "./game";

// ---------------------------------------------------------------------------
// Bot identity pool
// ---------------------------------------------------------------------------

const BOT_NAMES = [
  "mighty_26", "parker_designs", "pixel32_", "caseycreates", "acepulse",
  "epicgamer218", "artisticjohn82", "tycoon_master2", "itsdaniel", "VelvetStorm",
  "casper_the_dev", "solace_mover", "Uptolate", "ontheroad274", "quilted_fox",
  "cosmictoast", "shadowspark750", "Realnewyorker", "westcoastbaddie", "logansmith2005",
  "dylan_garcia76", "midnightmug", "breezy_k341", "hayden_garcia88", "Elephantlover12",
  "softball23", "snowball18", "finn-vibe24", "basecamp901", "vinny_d",
  "fennec", "Apiwarrior101",
];

const BOT_EMOJIS = [
  "🦊", "🐺", "🦁", "🐯", "🦅", "🐉", "🦄", "🎭", "🃏", "⚡",
  "🔥", "💎", "🌙", "🎯", "🏆", "🌊", "🎪", "🎲", "🦝", "🐼",
];

function randomBotUID(): string {
  const chars = "abcdefghijklmnopqrstuvwxyz0123456789";
  let uid = "bot_";
  for (let i = 0; i < 12; i++) {
    uid += chars[Math.floor(Math.random() * chars.length)];
  }
  return uid;
}

function shuffleArray<T>(arr: T[]): T[] {
  const a = [...arr];
  for (let i = a.length - 1; i > 0; i--) {
    const j = Math.floor(Math.random() * (i + 1));
    [a[i], a[j]] = [a[j], a[i]];
  }
  return a;
}

function generateBots(count: number, existingNames: Set<string>): LobbyPlayer[] {
  const available = shuffleArray(BOT_NAMES.filter((n) => !existingNames.has(n)));
  const emojiPool = shuffleArray([...BOT_EMOJIS]);
  const bots: LobbyPlayer[] = [];

  for (let i = 0; i < count; i++) {
    bots.push({
      uid: randomBotUID(),
      displayName: available[i % available.length] ?? `Player${i + 2}`,
      ready: true,
      emoji: emojiPool[i % emojiPool.length] ?? "🎴",
      isBot: true,
    });
  }

  return bots;
}

// ---------------------------------------------------------------------------
// fillWithBots — callable: fill remaining lobby slots with bot players
// ---------------------------------------------------------------------------

export const fillWithBots = onCall(async (request) => {
  if (!request.auth) throw new HttpsError("unauthenticated", "Must be signed in");

  const uid = request.auth.uid;
  const { lobbyId } = request.data as { lobbyId: string };
  if (!lobbyId) throw new HttpsError("invalid-argument", "lobbyId is required");

  const lobbyRef = getFirestore().collection("lobbies").doc(lobbyId);
  let finalLobby: Lobby | null = null;

  // Phase 1 — add bots to the players array but keep status unchanged.
  // We must NOT flip to "in_progress" here because the RTDB game state
  // hasn't been written yet.  Clients watch status == "in_progress" to
  // transition into the game view and immediately attach an RTDB listener;
  // if we flip status before RTDB is ready they see a nil state forever.
  await getFirestore().runTransaction(async (tx) => {
    const doc = await tx.get(lobbyRef);
    if (!doc.exists) throw new HttpsError("not-found", "Lobby not found");

    const lobby = doc.data() as Lobby;

    if (lobby.status !== "waiting" && lobby.status !== "full") return;
    if (lobby.players.some((p) => p.isBot)) return;
    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }

    const slotsNeeded = lobby.maxPlayers - lobby.players.length;
    if (slotsNeeded <= 0) return;

    const existingNames = new Set(lobby.players.map((p) => p.displayName));
    const bots = generateBots(slotsNeeded, existingNames);
    const updatedPlayers = [...lobby.players, ...bots];

    tx.update(lobbyRef, { players: updatedPlayers });
    finalLobby = { ...lobby, players: updatedPlayers };
  });

  if (!finalLobby) return { ok: true };

  // Phase 2 — write the full RTDB game state.  This must complete before
  // clients are told the game is ready so they always see a valid state.
  await initializeGame(lobbyId, finalLobby);

  // Phase 3 — now flip Firestore to "in_progress".  By this point RTDB
  // is already populated, so the iOS listener will find data immediately.
  await lobbyRef.update({ status: "in_progress" });

  return { ok: true };
});

// ---------------------------------------------------------------------------
// handleBotTurn — RTDB trigger: executes a move when it's a bot's turn
// ---------------------------------------------------------------------------

export const handleBotTurn = onValueWritten(
  { ref: "/games/{lobbyId}", instance: "tycooniosgame-default-rtdb" },
  async (event) => {
    const after = event.data.after.val() as RTDBGameState | null;
    if (!after || after.status !== "in_progress") return;

    const botUIDs: string[] = after.botUIDs ?? [];
    if (botUIDs.length === 0) return;
    if (!botUIDs.includes(after.currentPlayerUid)) return;

    // Simulate thinking time (1.5 – 3.5 seconds)
    const delay = 1500 + Math.random() * 2000;
    await new Promise((r) => setTimeout(r, delay));

    // Re-read state — bail if the turn has already moved on
    const gameRef = getDatabase().ref(`/games/${event.params.lobbyId}`);
    const snap = await gameRef.once("value");
    const state = snap.val() as RTDBGameState | null;

    if (!state || state.status !== "in_progress") return;
    if (state.currentPlayerUid !== after.currentPlayerUid) return;
    if (!botUIDs.includes(state.currentPlayerUid)) return;

    const botUID = state.currentPlayerUid;
    const botHand = state.players[botUID]?.hand ?? [];

    const action = chooseBotAction(botHand, state);

    if (action.type === "pass") {
      await applyPass(gameRef, state);
    } else {
      await applyPlay(gameRef, state, botUID, action.cards);
    }
  }
);

// ---------------------------------------------------------------------------
// Bot AI — greedy expert strategy
// ---------------------------------------------------------------------------

function chooseBotAction(hand: CardString[], state: RTDBGameState): GameAction {
  const currentTrick: CardString[][] = state.currentTrick ?? [];
  const isRevolution = state.isRevolutionActive;
  const settings = state.settings ?? {};

  if (currentTrick.length === 0) {
    return leadSingle(hand, isRevolution);
  }

  const topPlay = currentTrick[currentTrick.length - 1];
  const count = topPlay.length;
  const topAllJokers = topPlay.every((c) => c.startsWith("JKR"));

  // 3-Spade Reversal: solo 3♠ beats a solo joker
  if (
    settings.threeSpadeReversalEnabled !== false &&
    topAllJokers && count === 1 &&
    hand.includes("3S")
  ) {
    return { type: "play", cards: ["3S"] };
  }

  // Can't beat a pure-joker play with regular cards
  if (topAllJokers) return { type: "pass" };

  const topStrength = effectiveStrength(topPlay);
  const play = findLowestValidPlay(hand, count, topStrength, isRevolution);
  return play ?? { type: "pass" };
}

// Lead with the lowest single non-joker card; fall back to joker if hand is joker-only.
function leadSingle(hand: CardString[], isRevolution: boolean): GameAction {
  const nonJokers = hand.filter((c) => !c.startsWith("JKR"));

  if (nonJokers.length === 0) {
    return { type: "play", cards: [hand[0]] };
  }

  const sorted = [...nonJokers].sort((a, b) =>
    isRevolution
      ? cardStrength(b) - cardStrength(a)
      : cardStrength(a) - cardStrength(b)
  );

  return { type: "play", cards: [sorted[0]] };
}

// Find the weakest valid play of `count` cards that beats the top play.
// Jokers are held back as a last resort.
function findLowestValidPlay(
  hand: CardString[],
  count: number,
  topStrength: number,
  isRevolution: boolean
): GameAction | null {
  const nonJokers = hand.filter((c) => !c.startsWith("JKR"));
  const jokers = hand.filter((c) => c.startsWith("JKR"));

  // Group non-joker cards by rank
  const groups = new Map<string, CardString[]>();
  for (const card of nonJokers) {
    const rank = cardRankStr(card);
    if (!groups.has(rank)) groups.set(rank, []);
    groups.get(rank)!.push(card);
  }

  const candidates: CardString[][] = [];

  for (const [, cards] of groups) {
    if (cards.length >= count) {
      const strength = cardStrength(cards[0]);
      const beats = isRevolution ? strength < topStrength : strength > topStrength;
      if (beats) candidates.push(cards.slice(0, count));
    }
  }

  // Pure joker play — only when no regular play exists
  if (candidates.length === 0 && jokers.length >= count) {
    candidates.push(jokers.slice(0, count));
  }

  if (candidates.length === 0) return null;

  // Pick the weakest winning play (most conservative)
  candidates.sort((a, b) => {
    const sa = effectiveStrength(a);
    const sb = effectiveStrength(b);
    return isRevolution ? sb - sa : sa - sb;
  });

  return { type: "play", cards: candidates[0] };
}
