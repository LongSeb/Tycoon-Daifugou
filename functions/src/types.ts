// Shared TypeScript types for Tycoon multiplayer.
//
// Card encoding: rank initial + suit initial, e.g. "3C", "10H", "KS", "2D".
// Jokers: "JKR0", "JKR1".
// Rank strength (ascending): 3 < 4 < 5 < 6 < 7 < 8 < 9 < 10 < J < Q < K < A < 2 < JKR
// This mirrors the Rank enum raw values in TycoonDaifugouKit/Models/Card.swift.

export type CardString = string;

// ---------------------------------------------------------------------------
// Lobby (Firestore /lobbies/{lobbyId})
// ---------------------------------------------------------------------------

export interface LobbyPlayer {
  uid: string;
  displayName: string;
  ready: boolean;
  emoji?: string;
  title?: string;
  borderID?: string;
  equippedSkinID?: string;
  isBot?: boolean;
}

/** Mirrors the RuleSet struct in TycoonDaifugouKit. */
export interface LobbySettings {
  jokerCount: 0 | 1 | 2;
  revolutionEnabled: boolean;
  eightStopEnabled: boolean;
  threeSpadeReversalEnabled: boolean;
  bankruptcyEnabled: boolean;
  roundsPerGame: number;
}

export interface Lobby {
  status: "waiting" | "full" | "in_progress" | "finished" | "cancelled";
  matchType: "random" | "private" | "ranked";
  inviteCode: string | null;
  hostUid: string;
  players: LobbyPlayer[];
  maxPlayers: 2 | 3 | 4;
  createdAt: FirebaseFirestore.Timestamp;
  settings: Partial<LobbySettings>;
  /** When someone last took a seat (ms). */
  lastJoinedAt?: number;
  /**
   * Set (ms) once the match should start, until it does. Players whose app reports
   * presence must be heard from after this moment before cards are dealt.
   */
  startingAt?: number | null;
}

// ---------------------------------------------------------------------------
// Realtime Database (/games/{lobbyId})
//
// RTDBPlayer and RTDBGameState are the server's working copy and include every hand.
// What is stored, and what clients may read, is StoredGame — see store.ts.
// ---------------------------------------------------------------------------

export interface RTDBPlayer {
  displayName: string;
  emoji: string;
  title?: string;
  borderID?: string;
  equippedSkinID?: string;
  isBot?: boolean;
  hand: CardString[];
  /** 1-indexed finishing position this round (1 = Tycoon). null = still playing. */
  finishRank: number | null;
  connected: boolean;
}

export interface RTDBGameState {
  phase: "playing" | "trading" | "scoring" | "roundEnded" | "finished" | "abandoned";
  round: number;
  currentPlayerIndex: number;
  currentPlayerUid: string;
  /** UIDs in seat order — determines turn rotation. */
  playerOrder: string[];
  players: Record<string, RTDBPlayer>;
  /** Array of played hands since the last trick clear. Each hand is an array of card strings. */
  currentTrick: CardString[][];
  passCountSinceLastPlay: number;
  isRevolutionActive: boolean;
  /** Index into playerOrder of the player who made the last play (null if trick is empty). */
  lastPlayedByIndex: number | null;
  matchType: "random" | "private" | "ranked";
  settings: Partial<LobbySettings>;
  status: "in_progress" | "finished" | "abandoned";
  /** Completed round finish ranks keyed by round number (string). uid → 1-indexed finishRank. */
  roundResults?: Record<string, Record<string, number>>;
  /** Display name of the player who abandoned the game, if applicable. */
  abandonedBy?: string;
  /** UID of the defending Millionaire for this round; null in round 1. */
  defendingMillionaireUid?: string | null;
  /** UID of the bankrupt player this round (null if bankruptcy has not triggered). */
  bankruptedPlayerUid?: string | null;
  /** UIDs of bot players in this game; absent when no bots are present. */
  botUIDs?: string[];
  /** Monotonically incrementing counters — clients watch these to trigger animations. */
  eightStopEventCount?: number;
  revolutionEventCount?: number;
  counterRevolutionEventCount?: number;
  threeSpadeEventCount?: number;
  bankruptcyEventCount?: number;
  jokerPlayedCount?: number;
  /** Bumped on every applied move; lets writers detect that a turn already moved on. */
  moveCount?: number;
  updatedAt: number;
}

export type PublicPlayer = Omit<RTDBPlayer, "hand"> & { handCount: number };

export interface StoredGame {
  public: Omit<RTDBGameState, "players"> & { players: Record<string, PublicPlayer> };
  /** `moveCount` equals public.moveCount, so clients can tell the two halves belong together. */
  hands: Record<string, { cards?: CardString[]; moveCount: number }>;
}

// ---------------------------------------------------------------------------
// Actions (submitAction payload)
// ---------------------------------------------------------------------------

export interface PlayAction {
  type: "play";
  cards: CardString[];
}

export interface PassAction {
  type: "pass";
}

export type GameAction = PlayAction | PassAction;
