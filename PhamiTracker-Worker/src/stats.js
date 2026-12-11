// Pure helpers: turning recorded matches into "today", daily history and per-map stats,
// and deciding how soon each player should be polled again.

const DAY = 86_400_000;
const MINUTE = 60_000;

/** What a game's rank points are called. */
export const unitFor = (game) => ({ apex: "RP", valorant: "RR", lol: "LP" })[game] ?? "RP";

/** The game's name in notifications ("Apex", "VALORANT", "LOL"). */
export const gameTitle = (game) => ({ apex: "Apex", valorant: "VALORANT", lol: "LOL" })[game] ?? game;

/** Games whose accounts have a Riot tag (Name#TAG). */
export const hasTag = (game) => game === "valorant" || game === "lol";

export function lookupOf(player, state) {
  if (!hasTag(player.game)) return { name: player.name, tag: null };
  return { name: state?.name ?? player.name, tag: state?.tag ?? player.tag };
}

/** Local calendar day (YYYY-MM-DD) of `ts` for a client `tzOffset` minutes east of UTC. */
export function dayKey(ts, tzOffset) {
  return new Date(ts + tzOffset * MINUTE).toISOString().slice(0, 10);
}

/**
 * @param matches rows {ts, delta, score_after, kind, detail} in any order, covering at least `days`
 * @param currentScore the player's score right now (history is rebuilt backwards from it)
 */
export function summarize(matches, currentScore, { tzOffset = 0, days = 14, now = Date.now() } = {}) {
  const sorted = [...matches].sort((a, b) => b.ts - a.ts);
  const today = dayKey(now, tzOffset);

  const byDay = new Map();
  for (const m of sorted) {
    const key = dayKey(m.ts, tzOffset);
    const bucket = byDay.get(key) ?? { delta: 0, total: 0, matches: 0, wins: 0, losses: 0 };
    bucket.total += m.delta;
    if (m.kind === "match") {
      bucket.delta += m.delta;
      bucket.matches += 1;
      const won = m.detail?.won ?? (m.delta > 0);
      if (won) bucket.wins += 1;
      else bucket.losses += 1;
    }
    byDay.set(key, bucket);
  }

  // Walk back from today: the score at the end of day d-1 is the end of day d minus d's changes.
  const history = [];
  let endScore = currentScore;
  for (let i = 0; i < days; i++) {
    const key = dayKey(now - i * DAY, tzOffset);
    const bucket = byDay.get(key);
    history.push({ day: key, score: endScore, delta: bucket?.delta ?? 0, matches: bucket?.matches ?? 0 });
    if (endScore != null && bucket) endScore -= bucket.total;
  }
  history.reverse();

  const todayBucket = byDay.get(today) ?? { delta: 0, matches: 0, wins: 0, losses: 0 };
  const todayMatches = sorted.filter((m) => m.kind === "match" && dayKey(m.ts, tzOffset) === today);
  return {
    today: {
      delta: todayBucket.delta,
      matches: todayBucket.matches,
      wins: todayBucket.wins,
      losses: todayBucket.losses,
      best: todayMatches.length ? Math.max(...todayMatches.map((m) => m.delta)) : null,
      worst: todayMatches.length ? Math.min(...todayMatches.map((m) => m.delta)) : null,
      startScore: currentScore == null ? null : currentScore - (byDay.get(today)?.total ?? 0),
      // Running total after each of today's games, oldest first (the Today sparkline).
      series: todayMatches
        .slice()
        .reverse()
        .reduce((acc, m) => [...acc, (acc.at(-1) ?? 0) + m.delta], []),
    },
    history,
    maps: mapStats(sorted),
  };
}

export function mapStats(matches) {
  const maps = new Map();
  for (const m of matches) {
    const name = m.detail?.map;
    if (m.kind !== "match" || !name) continue;
    const entry = maps.get(name) ?? { map: name, matches: 0, delta: 0, wins: 0 };
    addGame(entry, m);
    maps.set(name, entry);
  }
  return [...maps.values()].sort((a, b) => b.matches - a.matches || b.delta - a.delta);
}

/** Adds one game to a per-map / per-character row, including kills and deaths when recorded. */
function addGame(entry, m) {
  entry.matches += 1;
  entry.delta += m.delta;
  if (m.detail?.won ?? (m.delta > 0)) entry.wins += 1;
  if (Number.isFinite(m.detail?.kills) && Number.isFinite(m.detail?.deaths)) {
    entry.kills = (entry.kills ?? 0) + m.detail.kills;
    entry.deaths = (entry.deaths ?? 0) + m.detail.deaths;
  }
}

/** RP/RR per legend (Apex) or agent (VALORANT), most played first. */
export function characterStats(matches) {
  const chars = new Map();
  for (const m of matches) {
    const name = m.detail?.legend ?? m.detail?.agent ?? m.detail?.champion;
    if (m.kind !== "match" || !name) continue;
    const entry = chars.get(name) ?? { name, matches: 0, delta: 0, wins: 0 };
    addGame(entry, m);
    chars.set(name, entry);
  }
  return [...chars.values()].sort((a, b) => b.matches - a.matches || b.delta - a.delta);
}

/**
 * Recap + records for a stretch of games (a ranked split / act): where it started and ended,
 * the peak, streaks, best day, biggest swings and the best legend/agent.
 */
export function periodStats(rows, { tzOffset = 0, game = "apex" } = {}) {
  const sorted = [...rows].sort((a, b) => a.ts - b.ts);
  const games = sorted.filter((m) => m.kind === "match");
  if (games.length === 0) return { games: 0 };
  const won = (m) => m.detail?.won ?? (m.delta > 0);

  const startScore = games[0].score_after - games[0].delta;
  let peak = { score: startScore, ts: games[0].ts };
  for (const m of sorted) if (m.score_after > peak.score) peak = { score: m.score_after, ts: m.ts };

  let longestWinStreak = 0;
  let run = 0;
  for (const m of games) {
    run = won(m) ? run + 1 : 0;
    longestWinStreak = Math.max(longestWinStreak, run);
  }
  const lastWon = won(games.at(-1));
  let streak = 0;
  for (let i = games.length - 1; i >= 0 && won(games[i]) === lastWon; i--) streak++;

  const days = new Map();
  for (const m of games) {
    const key = dayKey(m.ts, tzOffset);
    days.set(key, (days.get(key) ?? 0) + m.delta);
  }
  const bestDay = [...days].reduce((best, [day, delta]) => (!best || delta > best.delta ? { day, delta } : best), null);
  const gain = games.reduce((a, b) => (b.delta > a.delta ? b : a));
  const loss = games.reduce((a, b) => (b.delta < a.delta ? b : a));
  const characters = characterStats(games);
  const wins = games.filter(won).length;

  return {
    games: games.length,
    wins,
    losses: games.length - wins,
    net: games.reduce((sum, m) => sum + m.delta, 0),
    startScore,
    endScore: sorted.at(-1).score_after,
    peak,
    streak: { won: lastWon, count: streak },
    longestWinStreak,
    daysPlayed: days.size,
    bestDay: bestDay && bestDay.delta > 0 ? bestDay : null,
    biggestGain: gain.delta > 0 ? { delta: gain.delta, ts: gain.ts } : null,
    biggestLoss: loss.delta < 0 ? { delta: loss.delta, ts: loss.ts } : null,
    // Best by RP/RR gained, among legends/agents played at least twice when possible.
    topCharacter:
      [...characters].sort((a, b) => (b.matches > 1) - (a.matches > 1) || b.delta - a.delta)[0] ?? null,
    wrapped: wrappedStats(sorted, games, { game, startScore }),
  };
}

// About how long a game lasts: Apex game times are when it ended, VALORANT's when it started, so
// either way a session runs from its first to its last timestamp plus one game.
const GAME_MS = { apex: 20 * MINUTE, valorant: 40 * MINUTE, lol: 30 * MINUTE };

/**
 * The extra numbers for Split Wrapped: most played legend/agent, best map, sessions and roughly
 * how many hours they took, the best session, and the biggest climb (from a low point to a later
 * high, the comeback).
 */
export function wrappedStats(sorted, games, { game = "apex", startScore } = {}) {
  if (games.length === 0) return null;
  const gap = sessionGapMs(game);
  const sessions = [];
  for (const m of games) {
    const current = sessions.at(-1);
    if (current && m.ts - current.end < gap) {
      current.end = m.ts;
      current.games += 1;
      current.net += m.delta;
    } else {
      sessions.push({ start: m.ts, end: m.ts, games: 1, net: m.delta });
    }
  }
  const playedMs = sessions.reduce((sum, s) => sum + (s.end - s.start) + (GAME_MS[game] ?? GAME_MS.apex), 0);
  const best = sessions.reduce((a, b) => (b.net > a.net ? b : a));

  // Biggest climb: the most points from a low to a later high, over the whole score line (a rank
  // reset at the start of the split is a real low to climb back from).
  let low = { score: startScore ?? games[0].score_after - games[0].delta, ts: games[0].ts };
  let climb = null;
  for (const m of sorted) {
    if (m.score_after - low.score > (climb?.delta ?? 0)) climb = { delta: m.score_after - low.score, from: low.score, to: m.score_after, fromTs: low.ts, toTs: m.ts };
    if (m.score_after < low.score) low = { score: m.score_after, ts: m.ts };
  }

  const maps = mapStats(games).filter((m) => m.matches > 1 || games.length < 10);
  const bestMap = [...maps].sort((a, b) => b.delta - a.delta)[0] ?? null;
  return {
    mostPlayed: characterStats(games)[0] ?? null,
    bestMap: bestMap && bestMap.delta > 0 ? bestMap : null,
    sessions: sessions.length,
    hours: Math.max(1, Math.round(playedMs / (60 * MINUTE))),
    bestSession: best.net > 0 ? { net: best.net, games: best.games, ts: best.start } : null,
    biggestClimb: climb,
  };
}

/**
 * How long after a player's last game their session counts as over. VALORANT games only show up
 * once they've ended and last 30-45 minutes, so it needs room for a whole next game plus queue;
 * Apex games are short (and Apex also reports "in match").
 */
export const sessionIdleMs = (game) => (game === "valorant" || game === "lol" ? 75 : 45) * MINUTE;

/**
 * Two games this far apart (by their timestamps) are in different sessions. Same rule as the app
 * (Session.gapFor in insights.dart), the Last Session widget and the Live Activity.
 * VALORANT times are game starts, so its gap also allows for a game's length.
 */
// LOL game times are when a game ended, but a game (25-45 min) plus queue and champ select can put
// two back-to-back games 50+ minutes apart: 90 minutes keeps an evening in one session.
export const sessionGapMs = (game) =>
  ({ valorant: sessionIdleMs(game) + 45 * MINUTE, lol: 90 * MINUTE })[game] ?? sessionIdleMs(game);

/**
 * The player's most recent session from newest-first match rows, for the Last Session widget.
 * Same grouping as the app's Session (insights.dart): games closer together than the gap are one
 * session. VALORANT times are game starts, so its gap also allows for a game's length.
 */
export function latestSession(rows, game, now = Date.now()) {
  const gap = sessionGapMs(game);
  const played = rows.filter((m) => m.kind === "match").sort((a, b) => a.ts - b.ts);
  if (played.length === 0) return null;
  let first = played.length - 1;
  while (first > 0 && played[first].ts - played[first - 1].ts < gap) first--;
  const games = played.slice(first);
  const won = (m) => {
    const detail = typeof m.detail === "string" ? JSON.parse(m.detail || "{}") : m.detail ?? {};
    return detail.won ?? (m.delta > 0);
  };
  const wins = games.filter(won).length;
  let running = 0;
  return {
    games: games.length,
    wins,
    losses: games.length - wins,
    net: games.reduce((sum, m) => sum + m.delta, 0),
    best: Math.max(...games.map((m) => m.delta)),
    worst: Math.min(...games.map((m) => m.delta)),
    start: games[0].ts,
    end: games.at(-1).ts,
    startScore: games[0].score_after - games[0].delta,
    endScore: games.at(-1).score_after,
    // Running total after each game, oldest first (the sparkline).
    series: games.map((m) => (running += m.delta)),
    over: now - games.at(-1).ts >= gap,
  };
}

/** Apex RP swings bigger than this are season resets / corrections, not a single game. */
export const APEX_ADJUSTMENT_THRESHOLD = 1000;

export function isApexAdjustment(delta, prevState, nextState) {
  if (Math.abs(delta) >= APEX_ADJUSTMENT_THRESHOLD) return true;
  const before = prevState?.rank?.season;
  const after = nextState?.rank?.season;
  return before != null && after != null && before !== after;
}

/**
 * How long to wait before polling a player again. Close to real time while they're playing,
 * slower when they're clearly idle so the API budget goes to people mid-session.
 */
/** How often a player who isn't playing and hasn't opened the app today is checked. */
export const IDLE_POLL_MS = 15 * MINUTE;

export function nextPollDelay(game, { now, state, lastChangeAt, lastOpenedAt, errorCount = 0, rateLimited = false }) {
  if (rateLimited) return 2 * MINUTE;
  if (errorCount > 0) return Math.min(30 * MINUTE, MINUTE * 2 ** Math.min(errorCount, 5));
  const sinceChange = lastChangeAt ? now - lastChangeAt : Infinity;
  const sinceOpened = lastOpenedAt ? now - lastOpenedAt : Infinity;
  if (game === "apex") {
    if (state?.status?.online || state?.status?.inGame) return MINUTE;
    if (sinceChange < 20 * MINUTE) return MINUTE;
    // Idle: often while they use the app today, rarely otherwise (Apex's online flag shows them
    // logging in at the next check, then it's every minute again).
    return sinceOpened < DAY ? 3 * MINUTE : IDLE_POLL_MS;
  }
  if (game === "lol") {
    // Waiting for a match to show up for an LP change, or a game just finished: soon.
    if (state?.pendingSince || sinceChange < 20 * MINUTE) return MINUTE;
    // In a ranked game: LP only moves when it ends (20-40 minutes), so every 2 minutes is plenty.
    if (state?.status?.inGame) return 2 * MINUTE;
    return sinceOpened < DAY ? 3 * MINUTE : IDLE_POLL_MS;
  }
  // VALORANT has no online flag, so recent activity is the signal.
  if (state?.pendingSince || sinceChange < 60 * MINUTE) return MINUTE;
  if (sinceChange < 6 * 60 * MINUTE || sinceOpened < 30 * MINUTE) return 2 * MINUTE;
  return sinceOpened < DAY ? 5 * MINUTE : IDLE_POLL_MS;
}
