import type { LobbyPlayer } from "./types";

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

export function generateBots(count: number, existingNames: Set<string>): LobbyPlayer[] {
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
