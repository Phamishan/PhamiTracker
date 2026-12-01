// "Your Wrapped is ready": in the last week of a split (Apex, LOL) or act (VALORANT), each phone
// gets one notification per game, at its own random time. A phone's games land on different days
// (and never within WRAPPED_SPACING_MS of each other), spread over the week.

import { currentPeriod } from "./periods.js";
import { liveActivitiesEnabled, sendApns } from "./live.js";

const HOUR = 3_600_000;
const DAY = 24 * HOUR;
export const WRAPPED_WINDOW_MS = 7 * DAY;
/** Never two Wrapped notifications to one phone within this long. */
export const WRAPPED_SPACING_MS = 20 * HOUR;
/** Wrapped needs a few games to say anything (wrappedMinGames in the app). */
export const WRAPPED_MIN_GAMES = 5;
const GAMES = ["apex", "valorant", "lol"];
const NAMES = { apex: "Apex", valorant: "VALORANT", lol: "LOL" };

/** A small stable hash, so a phone's random times don't change between cron runs. */
function hash(text) {
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) h = Math.imul(h ^ text.charCodeAt(i), 16777619);
  return h >>> 0;
}

/**
 * When this phone hears about this game's Wrapped: in its own two-day slot of the last week (a
 * phone's games get different slots, in a per-phone order), at a random hour between 11:00 and
 * 21:00 Danish winter time (10-20 UTC).
 */
export function wrappedSendAt(token, game, periodKey, end) {
  const weekStart = end - WRAPPED_WINDOW_MS;
  const slot = (GAMES.indexOf(game) + hash(token)) % GAMES.length; // 0, 1, 2 -> days 0-1, 2-3, 4-5
  const r = hash(`${token}|${game}|${periodKey}`);
  const day = slot * 2 + (r % 2);
  const minute = 10 * 60 + ((r >>> 1) % (10 * 60));
  const dayStart = Math.floor((weekStart + day * DAY) / DAY) * DAY; // midnight UTC of that day
  const at = dayStart + minute * 60_000;
  // A slot that starts before the window (week starting late in the day): the window's start.
  return Math.min(Math.max(at, weekStart), end - HOUR);
}

/** Cron (every 15 minutes): sends the Wrapped notifications that are due. */
export async function notifyWrapped(env, now = Date.now()) {
  if (!liveActivitiesEnabled(env)) return 0;
  const devices = (
    await env.DB.prepare("SELECT token, sandbox, accounts FROM devices WHERE accounts IS NOT NULL AND accounts != '[]'").all()
  ).results;
  if (devices.length === 0) return 0;

  // The current split/act per game, and whether we're in its last week.
  const periods = {};
  for (const game of GAMES) {
    const p = await currentPeriod(env, game, now).catch(() => null);
    if (p && p.kind !== "recent" && p.end && now >= p.end - WRAPPED_WINDOW_MS && now < p.end) {
      periods[game] = { ...p, key: `${p.name}|${p.end}` };
    }
  }
  if (Object.keys(periods).length === 0) return 0;

  let sent = 0;
  for (const device of devices) {
    let accounts;
    try {
      accounts = JSON.parse(device.accounts);
    } catch {
      continue;
    }
    const lastSent = (
      await env.DB.prepare("SELECT MAX(sent_at) AS at FROM wrapped_notices WHERE token = ?").bind(device.token).first()
    )?.at;
    for (const { game, playerId } of accounts ?? []) {
      const p = periods[game];
      if (!p || !playerId) continue;
      if (now < wrappedSendAt(device.token, game, p.key, p.end)) continue;
      // Spread out: one game's notification today, the next one on another day.
      if (lastSent && now - lastSent < WRAPPED_SPACING_MS) break;
      const done = await env.DB.prepare("SELECT 1 AS done FROM wrapped_notices WHERE token = ? AND game = ? AND period = ?")
        .bind(device.token, game, p.key)
        .first();
      if (done) continue;
      const games = (
        await env.DB.prepare("SELECT COUNT(*) AS n FROM matches WHERE player_id = ? AND kind = 'match' AND ts >= ?")
          .bind(playerId, p.start)
          .first()
      )?.n ?? 0;
      if (games < WRAPPED_MIN_GAMES) continue;

      const noun = p.kind === "act" ? "act" : "split";
      const payload = {
        aps: {
          alert: {
            title: "🎁 YOUR WRAPPED IS READY",
            body: `Your ${NAMES[game]} ${p.name} Wrapped is ready: ${games} games, your best day and more. Have a look before the ${noun} ends!`,
          },
          sound: "default",
          "thread-id": `wrapped-${game}`,
        },
        game,
        open: "wrapped",
      };
      const res = await sendApns(env, device, payload, now, "alert").catch(() => ({ ok: false }));
      if (res.ok) {
        sent++;
        await env.DB.prepare("INSERT OR IGNORE INTO wrapped_notices (token, game, period, sent_at) VALUES (?, ?, ?, ?)")
          .bind(device.token, game, p.key, now)
          .run();
        break; // at most one per phone per run; the next game waits WRAPPED_SPACING_MS
      }
    }
  }
  return sent;
}
