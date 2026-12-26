import { isDeepStrictEqual } from "node:util";
import { getDatabase } from "firebase-admin/database";
import type { Reference } from "firebase-admin/database";
import { Timestamp } from "firebase-admin/firestore";
import type { DocumentReference, Transaction } from "firebase-admin/firestore";
import { generateBots } from "./botPlayers";
import type { Lobby, LobbyPlayer } from "./types";

// Who is really in the waiting room.
//
// A force-closed app can't say goodbye, so apps from 1.2 on call keepSeat every 10 seconds
// while they wait. The last time each player was heard from is kept in the Realtime
// Database under /presence/{uid}, which clients can neither read nor write.
//
// A player with no record for the lobby has an app that doesn't do this (1.1.2 and older)
// and is always taken to be there.

// Long enough to survive a network drop or a quick look at another app.
const GONE_AFTER_MS = 30 * 1000;
// To be dealt in, a player must have been heard from more recently than that.
const RECENT_MS = 15 * 1000;

/** uid → when they were last heard from in this lobby (ms). Players who don't report are absent. */
type LastSeen = Map<string, number>;

// ---------------------------------------------------------------------------
// Presence records
// ---------------------------------------------------------------------------

const presenceRef = (uid: string): Reference => getDatabase().ref(`/presence/${uid}`);

export async function markSeen(uid: string, lobbyId: string): Promise<void> {
  await presenceRef(uid).set({ lobbyId, seenAt: Date.now() });
}

/** Records the caller as present, if their app is one that will keep doing so. */
export async function reportSeen(
  uid: string,
  lobbyId: string,
  data: { reportsPresence?: unknown }
): Promise<void> {
  if (data.reportsPresence === true) await markSeen(uid, lobbyId);
}

/**
 * Joining is proof of life. Without this, a player returning to a lobby they vanished from
 * could lose the seat again to their own old record.
 */
export async function forgetSeen(uid: string): Promise<void> {
  await presenceRef(uid).remove();
}

export async function readLastSeen(lobbyId: string, players: LobbyPlayer[]): Promise<LastSeen> {
  const seen: LastSeen = new Map();
  await Promise.all(
    players.filter((p) => !p.isBot).map(async ({ uid }) => {
      const record = (await presenceRef(uid).once("value")).val();
      if (record?.lobbyId === lobbyId) seen.set(uid, record.seenAt);
    })
  );
  return seen;
}

function withoutGone(players: LobbyPlayer[], seen: LastSeen): LobbyPlayer[] {
  const cutoff = Date.now() - GONE_AFTER_MS;
  return players.filter((p) => (seen.get(p.uid) ?? Infinity) >= cutoff);
}

// ---------------------------------------------------------------------------
// Seats
// ---------------------------------------------------------------------------

/** Not started and not closed. */
export function isOpen(lobby: Lobby): boolean {
  return lobby.status === "waiting" || lobby.status === "full";
}

/** Adds bots to every free seat. */
export function fillSeats(lobby: Lobby): (players: LobbyPlayer[]) => LobbyPlayer[] {
  return (players) => {
    const free = lobby.maxPlayers - players.length;
    return free > 0
      ? [...players, ...generateBots(free, new Set(players.map((p) => p.displayName)))]
      : players;
  };
}

/** The lobby with `seats` as its players, and everything that follows from them. */
function reseat(lobby: Lobby, seats: LobbyPlayer[]): Lobby {
  // Bots mean the match is due to start, so a seat given up now goes to another bot.
  const hasBots = seats.some((p) => p.isBot);
  const players = hasBots ? fillSeats(lobby)(seats) : seats;
  const full = players.length >= lobby.maxPlayers;
  const starting = full && (hasBots || players.every((p) => p.ready));
  const hostUid = players.some((p) => p.uid === lobby.hostUid)
    ? lobby.hostUid
    : players.find((p) => !p.isBot)?.uid ?? lobby.hostUid;
  return {
    ...lobby,
    players,
    hostUid,
    status: full ? "full" : "waiting",
    startingAt: starting ? lobby.startingAt ?? Date.now() : null,
  };
}

/**
 * Frees the seats of players who are gone, applies `change` to the rest, and saves the
 * lobby. Returns it if the match can be dealt now: it is due to start, and every player who
 * reports presence has been heard from since it was. `presentUid` is making this very call.
 */
export async function settleLobby(
  tx: Transaction,
  ref: DocumentReference,
  lobby: Lobby,
  options: { presentUid?: string; change?: (players: LobbyPlayer[]) => LobbyPlayer[] } = {}
): Promise<Lobby | null> {
  const { presentUid, change = (players) => players } = options;
  const seen = await readLastSeen(ref.id, lobby.players);
  if (presentUid) seen.delete(presentUid);

  // With nobody left to hold up, an absent player may as well keep the seat: someone
  // sharing an invite code from another app shouldn't come back to a closed room.
  const here = change(withoutGone(lobby.players, seen));
  const next = reseat(lobby, here.some((p) => !p.isBot) ? here : change(lobby.players));

  // Most calls change nothing, and every write goes out to everyone in the room.
  const seats = ({ players, status, hostUid, startingAt }: Lobby) =>
    ({ players, status, hostUid, startingAt: startingAt ?? null });
  if (!isDeepStrictEqual(seats(next), seats(lobby))) tx.update(ref, seats(next));

  const { players, startingAt } = next;

  if (!startingAt) return null;
  const heardSince = Math.max(startingAt, Date.now() - RECENT_MS);
  return players.every((p) => (seen.get(p.uid) ?? Infinity) >= heardSince) ? next : null;
}

/**
 * Seats a player in an open lobby, in place of someone who is gone if need be. Returns
 * false if there is no room. The caller must have read the lobby in the same transaction,
 * so that simultaneous joins can't overwrite each other or overfill it.
 */
export async function takeSeat(
  tx: Transaction,
  ref: DocumentReference,
  lobby: Lobby,
  me: LobbyPlayer
): Promise<boolean> {
  if (!isOpen(lobby)) return false;
  if (lobby.players.some((p) => p.uid === me.uid)) return true;
  // About to start.
  if (lobby.players.some((p) => p.isBot)) return false;

  const here = withoutGone(lobby.players, await readLastSeen(ref.id, lobby.players));
  if (here.length >= lobby.maxPlayers) return false;

  const { players, status, hostUid, startingAt } = reseat(lobby, [...here, me]);
  tx.update(ref, {
    players,
    status,
    hostUid,
    startingAt,
    lastJoinedAt: Date.now(),
    // Taking over an empty room starts its clock again, or it could be swept right away.
    ...(here.length === 0 && { createdAt: Timestamp.now() }),
  });
  return true;
}
