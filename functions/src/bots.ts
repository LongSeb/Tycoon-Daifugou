import { onCall, HttpsError } from "firebase-functions/v2/https";
import { onValueWritten } from "firebase-functions/v2/database";
import { getFirestore } from "firebase-admin/firestore";
import { getDatabase, ServerValue } from "firebase-admin/database";
import type { CardString, GameAction, Lobby, LobbyPlayer, RTDBGameState } from "./types";
import { startGame, applyPass, applyPlay, cardRankStr, cardStrength, effectiveStrength } from "./game";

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
    if (!lobby.players.find((p) => p.uid === uid)) {
      throw new HttpsError("permission-denied", "You are not in this lobby");
    }

    if (lobby.players.some((p) => p.isBot)) {
      // An earlier attempt added the bots but may have died before starting the game.
      // Both phases below are idempotent, so finish the job.
      finalLobby = lobby;
      return;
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

  // Phase 2 — deal, then flip Firestore to "in_progress" so the iOS listener
  // finds data immediately.
  await startGame(lobbyRef, finalLobby);

  return { ok: true };
});

// ---------------------------------------------------------------------------
// handleBotTurn — RTDB trigger: executes a move when it's a bot's turn
// ---------------------------------------------------------------------------

export const handleBotTurn = onValueWritten(
  {
    ref: "/games/{lobbyId}",
    instance: "tycooniosgame-default-rtdb",
    // A bot that fails to move would strand the match. Retrying is safe: a move is only
    // written if the game hasn't changed, and the handler stops once the game has ended.
    retry: true,
  },
  async (event) => {
    const after = event.data.after.val() as RTDBGameState | null;
    if (!after || after.status !== "in_progress") return;

    const botUIDs: string[] = after.botUIDs ?? [];
    if (botUIDs.length === 0) return;
    if (!botUIDs.includes(after.currentPlayerUid)) return;

    // Simulate thinking time (0.9 – 2.75 seconds)
    const thinkingTime = 900 + Math.random() * 1850;
    const delay = process.env.FUNCTIONS_EMULATOR === "true" ? 25 : thinkingTime;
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

    const action = chooseBotAction(botHand, state, botUID);

    try {
      if (action.type === "pass") {
        await applyPass(gameRef, state);
      } else {
        await applyPlay(gameRef, state, botUID, action.cards);
      }
    } catch (error) {
      // Triggers are delivered at least once; a duplicate loses the race and has nothing to do.
      if (error instanceof HttpsError && error.code === "aborted") return;
      throw error;
    }
  }
);

// ---------------------------------------------------------------------------
// Bot AI — feature-weighted Hard/Expert strategy
// (port of Swift PolicyOpponent + LookaheadOpponent for the RTDB environment)
// ---------------------------------------------------------------------------

// Normalized rank strengths: 3 = 0.0, 4 = 1/12, …, 2 = 1.0, JKR = 1.0
const RANK_NAMES = ["3","4","5","6","7","8","9","10","J","Q","K","A","2"] as const;
const RANK_IDX: Record<string, number> = Object.fromEntries(
  RANK_NAMES.map((r, i) => [r, i])
);
const RANK_SPAN = 12.0;

interface BotWeights {
  cardsCleared: number;
  winLikelihood: number;
  comboIntegrity: number;
  cardValueSpent: number;
  passBias: number;
  effectiveRank: number;
  eightStopValue: number;
  jokerHoarding: number;
}

// Four personality presets — same weight vectors as the Swift FeatureWeights presets.
// Variety ensures bots in the same lobby feel distinct.
const BOT_PERSONALITIES: BotWeights[] = [
  // balanced: save trumps, intact combos, fight for lead selectively
  { cardsCleared: 1.4, winLikelihood: 0.9, comboIntegrity: 0.7, cardValueSpent: -1.6, passBias: -0.3, effectiveRank: 0.6, eightStopValue: 0.4, jokerHoarding: -1.8 },
  // counter: leans on effective-rank to confidently spend dominant cards
  { cardsCleared: 1.2, winLikelihood: 1.0, comboIntegrity: 0.5, cardValueSpent: -0.7, passBias: -0.5, effectiveRank: 1.2, eightStopValue: 0.5, jokerHoarding: -1.2 },
  // aggressive: dumps multi-card plays, fights for tempo, spends freely
  { cardsCleared: 1.2, winLikelihood: 0.8, comboIntegrity: 0.2, cardValueSpent: -0.5, passBias: -0.3, effectiveRank: 0.0, eightStopValue: 0.0, jokerHoarding: 0.0 },
  // endgameRusher: defensive base weights, ramps card-shedding late
  { cardsCleared: 0.9, winLikelihood: 0.8, comboIntegrity: 0.6, cardValueSpent: -0.5, passBias: -0.2, effectiveRank: 0.4, eightStopValue: 0.3, jokerHoarding: -0.6 },
];

/** Pick a personality from the bot's UID so it's consistent across turns. */
function botPersonality(botUID: string): BotWeights {
  let h = 5381;
  for (let i = 0; i < botUID.length; i++) h = ((h * 33) ^ botUID.charCodeAt(i)) >>> 0;
  return BOT_PERSONALITIES[h % BOT_PERSONALITIES.length];
}

/** Card strength in [0, 1]: 3 = 0.0, 2 = 1.0, JKR = 1.0. Revolution-aware. */
function normStr(card: CardString, isRevolution: boolean): number {
  const rank = cardRankStr(card);
  if (rank === "JKR") return 1.0;
  const raw = (RANK_IDX[rank] ?? 0) / RANK_SPAN;
  return isRevolution ? 1.0 - raw : raw;
}

// ----- Candidate generation -----

/** All valid lead plays: every same-rank group of size 1–4, plus joker plays. */
function leadCandidates(hand: CardString[]): CardString[][] {
  const nonJokers = hand.filter((c) => !c.startsWith("JKR"));
  const jokers    = hand.filter((c) =>  c.startsWith("JKR"));
  const groups = new Map<string, CardString[]>();
  for (const card of nonJokers) {
    const r = cardRankStr(card);
    if (!groups.has(r)) groups.set(r, []);
    groups.get(r)!.push(card);
  }
  const out: CardString[][] = [];
  for (const cards of groups.values()) {
    for (let n = 1; n <= Math.min(cards.length, 4); n++) out.push(cards.slice(0, n));
  }
  for (let n = 1; n <= Math.min(jokers.length, 2); n++) out.push(jokers.slice(0, n));
  return out;
}

/** All valid response plays that legally beat the top of the trick. */
function responseCandidates(
  hand: CardString[],
  count: number,
  topStrength: number,
  topAllJokers: boolean,
  isRevolution: boolean,
  settings: Record<string, unknown>
): CardString[][] {
  const nonJokers = hand.filter((c) => !c.startsWith("JKR"));
  const jokers    = hand.filter((c) =>  c.startsWith("JKR"));
  const out: CardString[][] = [];

  // All-joker top play: only the 3-Spade reversal can beat it
  if (topAllJokers) {
    if (settings.threeSpadeReversalEnabled !== false && count === 1 && hand.includes("3S")) {
      out.push(["3S"]);
    }
    return out;
  }

  const groups = new Map<string, CardString[]>();
  for (const card of nonJokers) {
    const r = cardRankStr(card);
    if (!groups.has(r)) groups.set(r, []);
    groups.get(r)!.push(card);
  }
  for (const cards of groups.values()) {
    if (cards.length >= count) {
      const str = cardStrength(cards[0]);
      const beats = isRevolution ? str < topStrength : str > topStrength;
      if (beats) out.push(cards.slice(0, count));
    }
  }
  // Jokers always beat non-joker tricks — include as a candidate and let scoring decide
  if (jokers.length >= count) out.push(jokers.slice(0, count));
  return out;
}

// ----- Tactical forced-move rules -----

/**
 * Returns a forced play if any tactical rule fires, else null.
 * Runs before scoring so obvious correct moves are never missed.
 */
function forcedPlay(
  candidates: CardString[][],
  hand: CardString[],
  state: RTDBGameState,
  settings: Record<string, unknown>
): CardString[] | null {
  // Rule A: going out beats any other consideration
  for (const cards of candidates) {
    if (cards.length === hand.length) return cards;
  }

  // Rule B: 3-Spade reversal onto a solo joker is a free trick win
  const trick = state.currentTrick ?? [];
  if (trick.length > 0) {
    const top = trick[trick.length - 1];
    if (
      top.every((c) => c.startsWith("JKR")) && top.length === 1 &&
      settings.threeSpadeReversalEnabled !== false &&
      candidates.some((c) => c.length === 1 && c[0] === "3S")
    ) {
      return ["3S"];
    }
  }

  return null;
}

// ----- Feature helpers -----

function feat_winLikelihood(cards: CardString[], state: RTDBGameState, isRevolution: boolean): number {
  if ((state.currentTrick ?? []).length === 0) return 0.0;
  if (cards.length === 0) return 0.0;
  if (cards.every((c) => c.startsWith("JKR"))) return 1.0;
  const top = state.currentTrick![state.currentTrick!.length - 1];
  if (top.every((c) => c.startsWith("JKR")) && top.length === 1 && cards.length === 1 && cards[0] === "3S") return 1.0;
  const rank = cardRankStr(cards[0]);
  if (rank === "JKR") return 1.0;
  const raw = (RANK_IDX[rank] ?? 0) / RANK_SPAN;
  return isRevolution ? 1.0 - raw : raw;
}

function feat_comboIntegrity(cards: CardString[], hand: CardString[]): number {
  const nonJokerHand = hand.filter((c) => !c.startsWith("JKR"));
  const groupSizes = new Map<string, number>();
  for (const c of nonJokerHand) {
    const r = cardRankStr(c);
    groupSizes.set(r, (groupSizes.get(r) ?? 0) + 1);
  }
  const combos = new Map([...groupSizes].filter(([, v]) => v >= 2));
  if (combos.size === 0) return 1.0;

  const playedByRank = new Map<string, number>();
  for (const c of cards.filter((c) => !c.startsWith("JKR"))) {
    const r = cardRankStr(c);
    playedByRank.set(r, (playedByRank.get(r) ?? 0) + 1);
  }
  let total = 0.0;
  for (const [rank, groupSize] of combos) {
    const played = playedByRank.get(rank) ?? 0;
    total += (played === 0 || played === groupSize) ? 1.0 : (groupSize - played) / groupSize;
  }
  return total / combos.size;
}

function feat_cardValueSpent(cards: CardString[], isRevolution: boolean): number {
  if (cards.length === 0) return 0.0;
  return cards.reduce((acc, c) => acc + normStr(c, isRevolution), 0) / cards.length;
}

/**
 * Effective rank: how dominant is this card among cards still held by opponents?
 * On lead, returns 0 (no trick to win — spending strong cards is irrelevant).
 * The Cloud Function has full RTDB visibility, so we compare directly against
 * opponents' actual hands rather than estimating from the played pile.
 */
function feat_effectiveRank(
  cards: CardString[],
  hand: CardString[],
  state: RTDBGameState,
  botUID: string,
  isRevolution: boolean
): number {
  if (cards.length === 0) return 0.0;
  if ((state.currentTrick ?? []).length === 0) return 0.0;

  const opponentCards: CardString[] = [];
  for (const [uid, pd] of Object.entries(state.players)) {
    if (uid !== botUID) opponentCards.push(...((pd as { hand?: CardString[] }).hand ?? []));
  }
  if (opponentCards.length === 0) return feat_cardValueSpent(cards, isRevolution);

  let sum = 0.0;
  for (const card of cards) {
    if (card.startsWith("JKR")) { sum += 1.0; continue; }
    const myStr = normStr(card, isRevolution);
    sum += opponentCards.filter((c) => normStr(c, isRevolution) <= myStr).length / opponentCards.length;
  }
  return sum / cards.length;
}

function feat_eightStop(
  cards: CardString[],
  hand: CardString[],
  state: RTDBGameState,
  settings: Record<string, unknown>
): number {
  if (settings.eightStopEnabled === false) return 0.0;
  if (!cards.some((c) => cardRankStr(c) === "8")) return 0.0;
  const handFraction = Math.min(hand.length / 13.0, 1.0);
  const trickPressure = (state.currentTrick ?? []).length === 0 ? 0.4 : 0.7;
  return Math.min(1.0, handFraction * trickPressure + 0.3);
}

function feat_jokerHoarding(cards: CardString[]): number {
  if (cards.length === 0) return 0.0;
  return cards.filter((c) => c.startsWith("JKR")).length / cards.length;
}

/** Linear dot-product score for a candidate play against the weight vector. */
function scoreCandidate(
  cards: CardString[],
  hand: CardString[],
  state: RTDBGameState,
  botUID: string,
  w: BotWeights,
  isRevolution: boolean,
  settings: Record<string, unknown>
): number {
  return (
    w.cardsCleared  * Math.min(cards.length / 4.0, 1.0) +
    w.winLikelihood * feat_winLikelihood(cards, state, isRevolution) +
    w.comboIntegrity * feat_comboIntegrity(cards, hand) +
    w.cardValueSpent * feat_cardValueSpent(cards, isRevolution) +
    w.effectiveRank  * feat_effectiveRank(cards, hand, state, botUID, isRevolution) +
    w.eightStopValue * feat_eightStop(cards, hand, state, settings) +
    w.jokerHoarding  * feat_jokerHoarding(cards)
  );
}

function chooseBotAction(hand: CardString[], state: RTDBGameState, botUID: string): GameAction {
  const trick      = state.currentTrick ?? [];
  const isRevolution = state.isRevolutionActive ?? false;
  const settings   = (state.settings ?? {}) as Record<string, unknown>;
  const weights    = botPersonality(botUID);
  const isLead     = trick.length === 0;

  const candidates: CardString[][] = isLead
    ? leadCandidates(hand)
    : (() => {
        const top = trick[trick.length - 1];
        return responseCandidates(
          hand, top.length, effectiveStrength(top),
          top.every((c) => c.startsWith("JKR")), isRevolution, settings
        );
      })();

  if (candidates.length === 0) return { type: "pass" };

  const forced = forcedPlay(candidates, hand, state, settings);
  if (forced) return { type: "play", cards: forced };

  // Score each candidate; pass score = passBias (baseline)
  let best: CardString[] | null = null;
  // The leader can't pass, so any legal lead beats the pass baseline.
  let bestScore = isLead ? -Infinity : weights.passBias;
  for (const cards of candidates) {
    const s = scoreCandidate(cards, hand, state, botUID, weights, isRevolution, settings);
    if (s > bestScore) { bestScore = s; best = cards; }
  }

  return best ? { type: "play", cards: best } : { type: "pass" };
}
