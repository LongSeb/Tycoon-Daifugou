import { randomInt } from "node:crypto";
import { onCall, HttpsError } from "firebase-functions/v2/https";
import { getDatabase, ServerValue } from "firebase-admin/database";
import type { Reference } from "firebase-admin/database";
import { getFirestore } from "firebase-admin/firestore";
import type { DocumentReference } from "firebase-admin/firestore";
import type {
  CardString,
  GameAction,
  Lobby,
  LobbySettings,
  RTDBGameState,
  RTDBPlayer,
  StoredGame,
} from "./types";
import { pack, readGame, unpack } from "./store";

// ---------------------------------------------------------------------------
// Deck constants — mirror TycoonDaifugouKit/Models/Card.swift
//
// Rank strength ascending: 3 < 4 < 5 < 6 < 7 < 8 < 9 < 10 < J < Q < K < A < 2 < JKR
// ---------------------------------------------------------------------------
const RANKS = ["3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A", "2"] as const;
const SUITS = ["C", "D", "H", "S"] as const;
export const RANK_STRENGTH: Record<string, number> = Object.fromEntries(
  RANKS.map((r, i) => [r, i])
);
RANK_STRENGTH["JKR"] = RANKS.length; // Joker beats everything

// ---------------------------------------------------------------------------
// Deck helpers
// ---------------------------------------------------------------------------

export function buildDeck(jokerCount: 0 | 1 | 2 = 0): CardString[] {
  const deck: CardString[] = [];
  for (const suit of SUITS) {
    for (const rank of RANKS) {
      deck.push(`${rank}${suit}`);
    }
  }
  for (let i = 0; i < jokerCount; i++) {
    deck.push(`JKR${i}`);
  }
  return deck;
}

function shuffleDeck(deck: CardString[]): CardString[] {
  const d = [...deck];
  for (let i = d.length - 1; i > 0; i--) {
    // Not Math.random: its future output can be worked out from cards already seen.
    const j = randomInt(i + 1);
    [d[i], d[j]] = [d[j], d[i]];
  }
  return d;
}

/** Deal the shuffled deck evenly — leftover cards go to earlier seats, matching the Swift engine. */
function dealCards(deck: CardString[], playerCount: number): CardString[][] {
  const base = Math.floor(deck.length / playerCount);
  const leftover = deck.length % playerCount;
  const hands: CardString[][] = [];
  let offset = 0;
  for (let i = 0; i < playerCount; i++) {
    const size = base + (i < leftover ? 1 : 0);
    hands.push(deck.slice(offset, offset + size));
    offset += size;
  }
  return hands;
}

export function cardRankStr(card: CardString): string {
  if (card.startsWith("JKR")) return "JKR";
  return card.slice(0, -1); // strip the suit initial
}

export function cardStrength(card: CardString): number {
  return RANK_STRENGTH[cardRankStr(card)] ?? -1;
}

/** For mixed hands (Joker + regular cards), the Joker acts as a wildcard matching
 *  the regular cards' rank. So K+Joker = 2 Kings and should compare with King's
 *  strength, not Joker's. Pure-Joker plays keep full Joker strength. */
export function effectiveStrength(cards: CardString[]): number {
  const nonJokers = cards.filter((c) => !c.startsWith("JKR"));
  if (nonJokers.length === 0) return RANK_STRENGTH["JKR"];
  return cardStrength(nonJokers[0]);
}

// ---------------------------------------------------------------------------
// initializeGame — called directly from setReady when all players are ready
// ---------------------------------------------------------------------------
async function initializeGame(lobbyId: string, lobby: Lobby): Promise<void> {
  // Merge caller settings on top of sane defaults so rules are always on
  // unless the host explicitly disabled them.
  const settings: Partial<LobbySettings> = {
    eightStopEnabled: true,
    revolutionEnabled: true,
    bankruptcyEnabled: true,
    threeSpadeReversalEnabled: true,
    roundsPerGame: 3,
    jokerCount: 2,
    ...lobby.settings,
  };
  const jokerCount = (settings.jokerCount ?? 0) as 0 | 1 | 2;

  const shuffled = shuffleDeck(buildDeck(jokerCount));
  const hands = dealCards(shuffled, lobby.players.length);

  // Starting player: whoever holds the 3 of Diamonds — mirrors newGame() in Swift
  const starterIndex = hands.findIndex((h) => h.includes("3D")) ?? 0;
  const playerOrder = lobby.players.map((p) => p.uid);

  const players: Record<string, RTDBPlayer> = {};
  lobby.players.forEach((p, i) => {
    players[p.uid] = {
      displayName: p.displayName,
      emoji: p.emoji ?? "🎴",
      ...(p.title && { title: p.title }),
      ...(p.borderID && { borderID: p.borderID }),
      ...(p.equippedSkinID && { equippedSkinID: p.equippedSkinID }),
      ...(p.isBot && { isBot: true }),
      hand: hands[i],
      finishRank: null,
      connected: true,
    };
  });

  const botUIDs = lobby.players.filter((p) => p.isBot).map((p) => p.uid);

  const gameState: RTDBGameState = {
    phase: "playing",
    round: 1,
    currentPlayerIndex: starterIndex,
    currentPlayerUid: playerOrder[starterIndex],
    playerOrder,
    players,
    currentTrick: [],
    passCountSinceLastPlay: 0,
    isRevolutionActive: false,
    lastPlayedByIndex: null,
    matchType: lobby.matchType,
    settings,
    status: "in_progress",
    defendingMillionaireUid: null,
    bankruptedPlayerUid: null,
    eightStopEventCount: 0,
    revolutionEventCount: 0,
    counterRevolutionEventCount: 0,
    threeSpadeEventCount: 0,
    bankruptcyEventCount: 0,
    jokerPlayedCount: 0,
    moveCount: 0,
    ...(botUIDs.length > 0 && { botUIDs }),
    updatedAt: ServerValue.TIMESTAMP as number,
  };

  // Create-if-absent: overlapping calls (double-tapped Ready, autofill racing Ready)
  // must never re-deal a game that has already started.
  await getDatabase()
    .ref(`/games/${lobbyId}`)
    .transaction((current) => (current === null ? pack(gameState) : undefined));
}

/**
 * Deals the game and only then announces it by moving the lobby to "in_progress".
 * If someone left or joined while the cards were being dealt, the deal is thrown away
 * and the lobby stays open, so nobody ends up in a game with a missing player.
 */
export async function startGame(lobbyRef: DocumentReference, lobby: Lobby): Promise<void> {
  await initializeGame(lobbyRef.id, lobby);

  const gameRef = getDatabase().ref(`/games/${lobbyRef.id}`);
  const game = await readGame(gameRef);
  const dealtTo = [...(game?.playerOrder ?? [])].sort().join();

  const matches = await getFirestore().runTransaction(async (tx) => {
    const current = (await tx.get(lobbyRef)).data() as Lobby | undefined;
    // Already started by an overlapping call, or cancelled in the meantime.
    if (!current || (current.status !== "waiting" && current.status !== "full")) return true;
    const seated = current.players.map((p) => p.uid).sort().join();
    if (game?.status !== "in_progress" || seated !== dealtTo) return false;
    tx.update(lobbyRef, { status: "in_progress" });
    return true;
  });
  if (matches) return;

  await gameRef.transaction((live: StoredGame | null) => {
    if (live === null) return null;
    return [...(unpack(live)?.playerOrder ?? [])].sort().join() === dealtTo ? null : undefined;
  });
  throw new HttpsError("failed-precondition", "Players changed while starting. Please try again.");
}

/** Ends a live game early. Returns false if it was no longer live, or `onlyIf` said no. */
export async function endGameEarly(
  gameRef: Reference,
  abandonedBy: string,
  onlyIf: (game: RTDBGameState) => boolean = () => true
): Promise<boolean> {
  const result = await gameRef.transaction((stored: StoredGame | null) => {
    if (stored === null) return null;
    const current = unpack(stored);
    if (current?.status !== "in_progress" || !onlyIf(current)) return undefined;
    return pack({
      ...current,
      status: "abandoned",
      phase: "abandoned",
      abandonedBy,
      updatedAt: ServerValue.TIMESTAMP as number,
    });
  });
  return result.committed && result.snapshot.exists();
}

// ---------------------------------------------------------------------------
// commitMove — write a move only if the game hasn't changed since it was read
// ---------------------------------------------------------------------------

/**
 * Applies a multi-path `update` atomically. Moves are computed from a snapshot, so
 * without this check a double-tap or a re-delivered bot trigger would apply the same
 * turn twice and overwrite whatever happened in between.
 */
async function commitMove(
  gameRef: Reference,
  state: RTDBGameState,
  update: Record<string, unknown>
): Promise<void> {
  const expected = state.moveCount ?? 0;
  const result = await gameRef.transaction((stored: StoredGame | null) => {
    // The SDK first runs this with an empty local cache; returning null makes it
    // fetch the real value and call again.
    if (stored === null) return null;
    const current = unpack(stored);
    if (current?.status !== "in_progress" || (current.moveCount ?? 0) !== expected) return undefined;
    for (const [path, value] of Object.entries(update)) {
      setPath(current as unknown as Record<string, unknown>, path, value);
    }
    current.moveCount = expected + 1;
    return pack(current);
  });
  if (!result.committed || !result.snapshot.exists()) {
    throw new HttpsError("aborted", "The game has already moved on");
  }
}

function setPath(root: Record<string, unknown>, path: string, value: unknown): void {
  const keys = path.split("/");
  const last = keys.pop() as string;
  let node = root;
  for (const key of keys) {
    if (typeof node[key] !== "object" || node[key] === null) node[key] = {};
    node = node[key] as Record<string, unknown>;
  }
  node[last] = value;
}

// ---------------------------------------------------------------------------
// submitAction — current player plays cards or passes
// ---------------------------------------------------------------------------
export const submitAction = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  const uid = request.auth.uid;
  const { lobbyId, action } = request.data as { lobbyId: string; action: GameAction };

  if (!lobbyId || !action) {
    throw new HttpsError("invalid-argument", "lobbyId and action are required");
  }

  const gameRef = getDatabase().ref(`/games/${lobbyId}`);
  const state = await readGame(gameRef);

  if (!state || state.status !== "in_progress") {
    throw new HttpsError("failed-precondition", "Game is not in progress");
  }
  if (state.currentPlayerUid !== uid) {
    throw new HttpsError("failed-precondition", "Not your turn");
  }

  if (action.type === "pass") {
    await applyPass(gameRef, state);
    return;
  }
  if (action.type === "play") {
    await applyPlay(gameRef, state, uid, action.cards);
    return;
  }

  throw new HttpsError("invalid-argument", "Unknown action type");
});

// ---------------------------------------------------------------------------
// applyPass
// ---------------------------------------------------------------------------
export async function applyPass(
  gameRef: Reference,
  state: RTDBGameState
): Promise<void> {
  // The leader must play — mirrors the Swift engine, which offers no pass on an empty trick.
  if ((state.currentTrick ?? []).length === 0) {
    throw new HttpsError("failed-precondition", "You can't pass when leading a trick");
  }

  const bankruptedUid = state.bankruptedPlayerUid ?? null;
  // Exclude finished and bankrupt players from the active count — mirrors Swift engine's
  // activeOtherCount which uses !hand.isEmpty && !isBankrupt.
  const activePlayers = state.playerOrder.filter(
    (u) => state.players[u].finishRank == null && u !== bankruptedUid
  );
  const newPassCount = state.passCountSinceLastPlay + 1;

  // The player who made the last play doesn't need to pass — but only if they are still
  // active (not finished, not bankrupt). If they finished on that play their slot is already
  // excluded from activePlayers, so subtracting 1 would be an off-by-one.
  const lastPlayedUid = state.lastPlayedByIndex != null
    ? state.playerOrder[state.lastPlayedByIndex]
    : null;
  const lastPlayerStillActive = lastPlayedUid !== null &&
    state.players[lastPlayedUid]?.finishRank == null &&
    lastPlayedUid !== bankruptedUid;
  const passesNeeded = activePlayers.length - (lastPlayerStillActive ? 1 : 0);

  // Trick clears when all other active players have passed
  const trickClears =
    state.lastPlayedByIndex != null && newPassCount >= passesNeeded;

  let update: Record<string, unknown>;

  if (trickClears) {
    // Give the lead back to whoever made the last play; if that player is
    // finished or bankrupt, advance to the next active seat.
    let leadIndex = state.lastPlayedByIndex!;
    const leadUid = state.playerOrder[leadIndex];
    if (state.players[leadUid]?.finishRank != null || leadUid === bankruptedUid) {
      leadIndex = nextActivePlayerIndex(leadIndex, state.playerOrder, state.players, bankruptedUid);
    }
    update = {
      currentPlayerIndex: leadIndex,
      currentPlayerUid: state.playerOrder[leadIndex],
      currentTrick: [],
      passCountSinceLastPlay: 0,
      lastPlayedByIndex: null,
      updatedAt: ServerValue.TIMESTAMP,
    };
  } else {
    const nextIndex = nextActivePlayerIndex(
      state.currentPlayerIndex,
      state.playerOrder,
      state.players,
      bankruptedUid
    );
    update = {
      currentPlayerIndex: nextIndex,
      currentPlayerUid: state.playerOrder[nextIndex],
      passCountSinceLastPlay: newPassCount,
      updatedAt: ServerValue.TIMESTAMP,
    };
  }

  await commitMove(gameRef, state, update);
}

// ---------------------------------------------------------------------------
// applyPlay
// ---------------------------------------------------------------------------
export async function applyPlay(
  gameRef: Reference,
  state: RTDBGameState,
  uid: string,
  cards: CardString[]
): Promise<void> {
  // RTDB drops both empty arrays and empty objects — normalise on read
  const currentTrick: CardString[][] = state.currentTrick ?? [];
  const settings = state.settings ?? {};

  const player = state.players[uid];

  // Verify card ownership. Duplicates must be rejected explicitly: ["2S","2S"] would
  // otherwise pass the per-card check and count as a pair.
  if (!Array.isArray(cards) || new Set(cards).size !== cards.length) {
    throw new HttpsError("invalid-argument", "Cards must be a list of distinct cards");
  }
  const hand = player.hand ?? [];
  for (const card of cards) {
    if (!hand.includes(card)) {
      throw new HttpsError("failed-precondition", `Card ${card} not in hand`);
    }
  }

  // Validate hand type (1–4 of same rank, or Joker plays)
  validateHandType(cards);

  // Validate the play beats the current trick top
  if (currentTrick.length > 0) {
    const topPlay = currentTrick[currentTrick.length - 1];
    validateBeats(cards, topPlay, state.isRevolutionActive, settings.threeSpadeReversalEnabled ?? true);
  }

  const currentIndex = state.playerOrder.indexOf(uid);
  const newHand = hand.filter((c) => !cards.includes(c));
  const newTrick = [...currentTrick, cards];

  const playerFinished = newHand.length === 0;
  const alreadyFinished = countFinished(state);
  const playerFinishRank = playerFinished ? alreadyFinished + 1 : null;
  const playerCount = state.playerOrder.length;

  // Bankruptcy: fires when the first finisher (rank 1) is not the defending Millionaire.
  // Applies for 3+ players; mirrors Bankruptcy.shouldTrigger in the Swift engine.
  const bankruptcyFires =
    (settings.bankruptcyEnabled ?? true) &&
    playerCount >= 3 &&
    playerFinished &&
    playerFinishRank === 1 &&
    state.defendingMillionaireUid != null &&
    uid !== state.defendingMillionaireUid;

  // Carry forward any already-bankrupt player from earlier this round; or set it now.
  const newBankruptedUid: string | null = bankruptcyFires
    ? state.defendingMillionaireUid!
    : (state.bankruptedPlayerUid ?? null);

  // Revolution: 4-of-a-kind (including Joker wildcard) flips rank order if enabled.
  // A mixed play like 3×Nine + Joker = 4 Nines and must also trigger revolution.
  const nonJokers = cards.filter((c) => !c.startsWith("JKR"));
  const isQuad = cards.length === 4 && nonJokers.length > 0;
  const newRevolution =
    isQuad && (settings.revolutionEnabled ?? true)
      ? !state.isRevolutionActive
      : state.isRevolutionActive;

  // 8-Stop: all played cards are 8s → clear the trick, same player leads again
  const is8Stop =
    (settings.eightStopEnabled ?? true) &&
    nonJokers.length > 0 &&
    nonJokers.every((c) => cardRankStr(c) === "8");

  // 3-Spade Reversal: solo 3♠ beating a solo Joker
  const topPlay = currentTrick.length > 0 ? currentTrick[currentTrick.length - 1] : null;
  const isThreeSpadeReversal =
    (settings.threeSpadeReversalEnabled ?? true) &&
    cards.length === 1 &&
    cards[0] === "3S" &&
    topPlay !== null &&
    topPlay.length === 1 &&
    topPlay[0].startsWith("JKR");

  // Players still active after this move (bankrupt player excluded — they are done).
  const remainingActive = state.playerOrder.filter((u) => {
    if (u === uid) return !playerFinished;
    if (newBankruptedUid && u === newBankruptedUid) return false;
    return state.players[u].finishRank == null;
  });

  // Round ends when only 0 or 1 players remain without a finish rank
  const roundOver = remainingActive.length <= 1;

  let update: Record<string, unknown> = {
    [`players/${uid}/hand`]: newHand,
    isRevolutionActive: newRevolution,
    updatedAt: ServerValue.TIMESTAMP,
  };

  // Increment event counters so clients can trigger animations reliably
  if (isQuad && (settings.revolutionEnabled ?? true)) {
    update["revolutionEventCount"] = (state.revolutionEventCount ?? 0) + 1;
    if (state.isRevolutionActive) {
      update["counterRevolutionEventCount"] = (state.counterRevolutionEventCount ?? 0) + 1;
    }
  }
  const jokerCount = cards.filter((c) => c.startsWith("JKR")).length;
  if (jokerCount > 0) {
    update["jokerPlayedCount"] = (state.jokerPlayedCount ?? 0) + jokerCount;
  }
  if (isThreeSpadeReversal) {
    update["threeSpadeEventCount"] = (state.threeSpadeEventCount ?? 0) + 1;
  }
  if (bankruptcyFires) {
    update["bankruptedPlayerUid"] = newBankruptedUid;
    update["bankruptcyEventCount"] = (state.bankruptcyEventCount ?? 0) + 1;
  }

  if (playerFinished) {
    update[`players/${uid}/finishRank`] = playerFinishRank;
  }

  if (roundOver) {
    // Auto-assign last place to the one remaining active player (the Beggar)
    if (remainingActive.length === 1) {
      const beggar = remainingActive[0];
      update[`players/${beggar}/finishRank`] = alreadyFinished + (playerFinished ? 2 : 1);
    }

    // Build effective finish ranks for this completed round.
    // Some players finished in earlier turns (already in DB state); the current player
    // and any final beggar were just computed above but not yet written to DB.
    const effectiveRanks: Record<string, number> = {};
    state.playerOrder.forEach((pUid) => {
      if (state.players[pUid].finishRank != null) effectiveRanks[pUid] = state.players[pUid].finishRank!;
    });
    if (playerFinished && playerFinishRank != null) effectiveRanks[uid] = playerFinishRank;
    if (remainingActive.length === 1) {
      const beggar = remainingActive[0];
      effectiveRanks[beggar] = alreadyFinished + (playerFinished ? 2 : 1);
    }
    // Bankrupt player always finishes last (Beggar).
    if (newBankruptedUid && effectiveRanks[newBankruptedUid] == null) {
      effectiveRanks[newBankruptedUid] = playerCount;
    }

    // Persist this round's results so they survive the per-round finishRank reset.
    // Use a non-integer key prefix ("r") to prevent RTDB from coercing this dict
    // into a sparse array when clients read the snapshot.
    update[`roundResults/r${state.round}`] = effectiveRanks;

    const maxRounds = settings.roundsPerGame ?? 3;

    if (state.round >= maxRounds) {
      update["status"] = "finished";
      update["phase"] = "roundEnded";
    } else {
      // Start next round: reshuffle, redeal, card exchange, reset per-round state
      const jokerCount = (settings.jokerCount ?? 2) as 0 | 1 | 2;
      const newDeck = shuffleDeck(buildDeck(jokerCount));
      const newHands = dealCards(newDeck, state.playerOrder.length);

      const handsByUid: Record<string, CardString[]> = {};
      state.playerOrder.forEach((pUid, i) => { handsByUid[pUid] = [...newHands[i]]; });

      // The exchange is a core rule, not part of the Bankruptcy toggle — mirrors Trading.swift.
      executeTrade(handsByUid, effectiveRanks, state.playerOrder.length);

      // Rounds 2+: Beggar (last-place finisher) leads — mirrors Trading.swift startNextRound.
      // Use an explicit loop with Number() coercion so any RTDB type quirk can't break the find.
      let beggarUid: string | undefined;
      let highestRank = -1;
      for (const [pUid, rank] of Object.entries(effectiveRanks)) {
        const r = Number(rank);
        if (!Number.isNaN(r) && r > highestRank) { highestRank = r; beggarUid = pUid; }
      }
      const beggarIndex = beggarUid !== undefined ? state.playerOrder.indexOf(beggarUid) : -1;
      const fallbackIndex = state.playerOrder.findIndex((pUid) => handsByUid[pUid]?.includes("3D"));
      const newStarterIndex = beggarIndex >= 0 ? beggarIndex : (fallbackIndex >= 0 ? fallbackIndex : 0);

      // The rank-1 finisher from this round defends their title next round.
      const newDefendingUid = Object.entries(effectiveRanks).find(([, r]) => r === 1)?.[0] ?? null;

      state.playerOrder.forEach((pUid) => {
        update[`players/${pUid}/hand`] = handsByUid[pUid];
        update[`players/${pUid}/finishRank`] = null;
      });

      update["round"] = state.round + 1;
      update["phase"] = "playing";
      update["currentPlayerIndex"] = newStarterIndex;
      update["currentPlayerUid"] = state.playerOrder[newStarterIndex];
      update["currentTrick"] = [];
      update["passCountSinceLastPlay"] = 0;
      update["isRevolutionActive"] = false;
      update["lastPlayedByIndex"] = null;
      update["defendingMillionaireUid"] = newDefendingUid;
      update["bankruptedPlayerUid"] = null;
    }
  } else if (is8Stop) {
    // Trick clears but the same player leads again — unless they just finished, in which
    // case advance to the next active seat (same logic as when a finished player wins a trick).
    const updatedPlayersFor8Stop = playerFinished
      ? { ...state.players, [uid]: { ...player, hand: newHand, finishRank: playerFinishRank } }
      : state.players;
    const eightStopLeadIndex = playerFinished
      ? nextActivePlayerIndex(currentIndex, state.playerOrder, updatedPlayersFor8Stop, newBankruptedUid)
      : currentIndex;
    update = {
      ...update,
      currentPlayerIndex: eightStopLeadIndex,
      currentPlayerUid: state.playerOrder[eightStopLeadIndex],
      currentTrick: [],
      passCountSinceLastPlay: 0,
      lastPlayedByIndex: null,
      eightStopEventCount: (state.eightStopEventCount ?? 0) + 1,
    };
  } else if (isThreeSpadeReversal) {
    // Trick clears; the 3♠ player wins the lead — unless they finished on this play.
    const updatedPlayersFor3S = playerFinished
      ? { ...state.players, [uid]: { ...player, hand: newHand, finishRank: playerFinishRank } }
      : state.players;
    const threeSpadeLeadIndex = playerFinished
      ? nextActivePlayerIndex(currentIndex, state.playerOrder, updatedPlayersFor3S, newBankruptedUid)
      : currentIndex;
    update = {
      ...update,
      currentPlayerIndex: threeSpadeLeadIndex,
      currentPlayerUid: state.playerOrder[threeSpadeLeadIndex],
      currentTrick: [],
      passCountSinceLastPlay: 0,
      lastPlayedByIndex: null,
    };
  } else {
    // Normal play: advance to the next active player (skipping bankrupt).
    const updatedPlayers = playerFinished
      ? { ...state.players, [uid]: { ...player, hand: newHand, finishRank: playerFinishRank } }
      : state.players;
    const nextIndex = nextActivePlayerIndex(
      currentIndex,
      state.playerOrder,
      updatedPlayers,
      newBankruptedUid
    );
    update = {
      ...update,
      currentPlayerIndex: nextIndex,
      currentPlayerUid: state.playerOrder[nextIndex],
      currentTrick: newTrick,
      passCountSinceLastPlay: 0,
      lastPlayedByIndex: currentIndex,
    };
  }

  await commitMove(gameRef, state, update);
}

// ---------------------------------------------------------------------------
// Hand validation
// ---------------------------------------------------------------------------

function validateHandType(cards: CardString[]): void {
  if (cards.length < 1 || cards.length > 4) {
    throw new HttpsError("invalid-argument", `Invalid hand size: ${cards.length}`);
  }
  const nonJokers = cards.filter((c) => !c.startsWith("JKR"));
  // Pure Joker plays (solo or pair) are always legal as trump
  if (nonJokers.length === 0) return;

  const ranks = new Set(nonJokers.map(cardRankStr));
  if (ranks.size !== 1) {
    throw new HttpsError(
      "invalid-argument",
      "All non-Joker cards must share the same rank"
    );
  }
}

function validateBeats(
  played: CardString[],
  topPlay: CardString[],
  revolutionActive: boolean,
  threeSpadeReversalEnabled: boolean
): void {
  if (played.length !== topPlay.length) {
    throw new HttpsError(
      "invalid-argument",
      `Must play ${topPlay.length} card(s) to match the trick`
    );
  }

  const playedAllJokers = played.every((c) => c.startsWith("JKR"));
  const topAllJokers = topPlay.every((c) => c.startsWith("JKR"));

  // Double Joker can only be beaten by nothing — it always wins
  if (topAllJokers && topPlay.length === 2) {
    throw new HttpsError("failed-precondition", "Cannot beat a double Joker play");
  }

  // 3-Spade Reversal: solo 3♠ beats a solo Joker
  if (
    threeSpadeReversalEnabled &&
    played.length === 1 &&
    played[0] === "3S" &&
    topAllJokers &&
    topPlay.length === 1
  ) {
    return;
  }

  // Solo Joker cannot be beaten by another solo Joker — mirrors Swift engine which
  // rejects any play against an isSoloJoker top except the 3♠ reversal above.
  if (topAllJokers && topPlay.length === 1 && playedAllJokers && played.length === 1) {
    throw new HttpsError("failed-precondition", "A solo Joker cannot be beaten by another solo Joker");
  }

  // Solo Joker is beaten only by 3♠ reversal (handled above)
  if (topAllJokers && !playedAllJokers) {
    throw new HttpsError("failed-precondition", "Cannot beat a Joker play with regular cards");
  }

  // Joker always beats any regular hand
  if (playedAllJokers) return;

  const playedStrength = effectiveStrength(played);
  const topStrength = effectiveStrength(topPlay);

  const beats = revolutionActive
    ? playedStrength < topStrength
    : playedStrength > topStrength;

  if (!beats) {
    throw new HttpsError("failed-precondition", "Played hand does not beat the top of the trick");
  }
}

// ---------------------------------------------------------------------------
// abandonGame — current player forfeits, ends the game for everyone
// ---------------------------------------------------------------------------
export const abandonGame = onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Must be signed in");
  }

  const uid = request.auth.uid;
  const { lobbyId } = request.data as { lobbyId: string };

  if (!lobbyId) {
    throw new HttpsError("invalid-argument", "lobbyId is required");
  }

  const gameRef = getDatabase().ref(`/games/${lobbyId}`);
  const state = await readGame(gameRef);

  if (!state || state.status !== "in_progress") {
    throw new HttpsError("failed-precondition", "Game is not in progress");
  }

  const player = state.players[uid];
  if (!player) {
    throw new HttpsError("permission-denied", "You are not in this game");
  }

  await endGameEarly(gameRef, player.displayName);

  return { ok: true };
});

// ---------------------------------------------------------------------------
// Card exchange between ranks at the start of each new round
// ---------------------------------------------------------------------------

function executeTrade(
  handsByUid: Record<string, CardString[]>,
  finishRanks: Record<string, number>,
  playerCount: number
): void {
  const byRank = Object.entries(finishRanks).sort(([, a], [, b]) => a - b);
  if (byRank.length < 2) return;

  const trades: Array<{ topUid: string; bottomUid: string; count: number }> = [];

  // Tycoon (rank 1) ↔ Beggar (rank last): always 2 cards — mirrors Trading.swift
  trades.push({
    topUid: byRank[0][0],
    bottomUid: byRank[byRank.length - 1][0],
    count: 2,
  });

  // Millionaire (rank 2) ↔ Poor (rank 3) in 4-player only: 1 card
  if (playerCount === 4 && byRank.length === 4) {
    trades.push({ topUid: byRank[1][0], bottomUid: byRank[2][0], count: 1 });
  }

  for (const { topUid, bottomUid, count } of trades) {
    const topHand = [...handsByUid[topUid]];
    const bottomHand = [...handsByUid[bottomUid]];

    // Beggar gives their strongest `count` cards to Tycoon
    const bottomSorted = [...bottomHand].sort((a, b) => cardStrength(b) - cardStrength(a));
    const bottomGives = bottomSorted.slice(0, count);

    // Tycoon gives their weakest `count` cards to Beggar
    const topSorted = [...topHand].sort((a, b) => cardStrength(a) - cardStrength(b));
    const topGives = topSorted.slice(0, count);

    handsByUid[topUid] = topHand.filter((c) => !topGives.includes(c)).concat(bottomGives);
    handsByUid[bottomUid] = bottomHand.filter((c) => !bottomGives.includes(c)).concat(topGives);
  }
}

// ---------------------------------------------------------------------------
// Turn helpers
// ---------------------------------------------------------------------------

function nextActivePlayerIndex(
  currentIndex: number,
  playerOrder: string[],
  players: Record<string, RTDBPlayer | { finishRank: number | null }>,
  bankruptedPlayerUid?: string | null
): number {
  const count = playerOrder.length;
  let next = (currentIndex + 1) % count;
  // Skip players who have already finished or are bankrupt; guard prevents infinite loop
  for (let guard = 0; guard < count; guard++) {
    const uid = playerOrder[next];
    if (players[uid]?.finishRank == null && uid !== bankruptedPlayerUid) break;
    next = (next + 1) % count;
  }
  return next;
}

function countFinished(state: RTDBGameState): number {
  return state.playerOrder.filter((u) => state.players[u].finishRank != null).length;
}
