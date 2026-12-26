import type { Reference } from "firebase-admin/database";
import type { CardString, RTDBGameState, StoredGame } from "./types";

// A game is worked on as one RTDBGameState but stored in two halves, so that no client
// can ever download another player's cards:
//
//   /games/{id}/public       everything on the table; hands appear only as handCount
//   /games/{id}/hands/{uid}  that player's cards, readable by them alone
//
// Both halves are always written together, stamped with the same moveCount.

export function pack(state: RTDBGameState): StoredGame {
  const moveCount = state.moveCount ?? 0;
  const players: StoredGame["public"]["players"] = {};
  const hands: StoredGame["hands"] = {};
  for (const [uid, { hand, ...shown }] of Object.entries(state.players)) {
    const cards = hand ?? [];
    players[uid] = { ...shown, handCount: cards.length };
    hands[uid] = { cards, moveCount };
  }
  return { public: { ...state, moveCount, players }, hands };
}

/** Returns null for a missing game, or one left over from before hands were private. */
export function unpack(stored: StoredGame | null | undefined): RTDBGameState | null {
  if (!stored?.public) return null;
  const players: RTDBGameState["players"] = {};
  for (const [uid, { handCount: _handCount, ...shown }] of Object.entries(stored.public.players ?? {})) {
    // RTDB drops empty arrays, so a player who is out has no `cards`.
    const cards: CardString[] = stored.hands?.[uid]?.cards ?? [];
    players[uid] = { ...shown, hand: cards };
  }
  return { ...stored.public, players };
}

export async function readGame(gameRef: Reference): Promise<RTDBGameState | null> {
  return unpack((await gameRef.once("value")).val());
}
