// PhamiTracker API + poller.
//
//   POST   /v1/players                 link an account  {game, name, tag?, platform, region?, uid?}
//                                      (Apex: `uid` instead of `name` links that exact account)
//   GET    /v1/players/:id             dashboard summary  ?tzOffset=<min east of UTC>&days=&refresh=1
//   GET    /v1/players/:id/widget      compact payload for the iOS widgets  ?tzOffset=
//   GET    /v1/players/:id/history     daily scores for the climb chart  ?days=<n, 0 = all time>&tzOffset=
//   GET    /v1/players/:id/breakdown   By Legend/Agent and By Map over every recorded game
//   GET    /v1/players/:id/games       every game on one legend/agent or map  ?by=character|map&name=&range=split|all
//   DELETE /v1/players/:id             stop tracking
//   POST   /v1/notifications           push notifications about favourites and own goals
//                                      {token, sandbox?, follows: [{game, name, tag?, platform, region?}],
//                                       goals: [{playerId, label, targetScore}]}
//   DELETE /v1/notifications/:token    notifications turned off
//   POST   /v1/live/subscribe          auto Live Activities: push-to-start token  {token, sandbox?, players: [ids]}
//   DELETE /v1/live/subscribe/:token   setting turned off
//   POST   /v1/players/:id/live-activity          register a Live Activity push token  {token, sandbox?, startScore?}
//   DELETE /v1/players/:id/live-activity/:token   the activity ended
//   GET    /v1/apex/maps               Apex map rotation
//   GET    /v1/apex/season             Current season + ranked split dates
//   GET    /v1/valorant/matches/:id    full scoreboard for one VALORANT match  ?region=
//   GET    /v1/search                  look anyone up without tracking them
//   GET    /v1/premier                 a VALORANT Premier team and its league matches  ?name=&tag=
//   POST   /v1/leaderboard             you and your favourites ranked by points this week / split
//   GET    /v1/lol/matches/:id         full scoreboard for one LOL (League of Legends) match  ?server=
//   GET    /v1/cs2/player              one CS2 player, Premier (Leetify) and FACEIT together  ?q=<Steam link/ID or FACEIT nickname>
//   GET    /v1/cs2/leetify             a CS2 player from Leetify (Premier, FACEIT, ratings)  ?q=<Steam link/ID>
//   GET    /v1/cs2/leetify/matches/:id one Leetify match's scoreboard
//   GET    /v1/cs2/faceit              a CS2 player from FACEIT (Elo, level, matches)  ?q=<nickname>
//   GET    /v1/cs2/faceit/matches/:id  one FACEIT match's scoreboard
//                                      ?game=&name=&tag=&platform=&region=&tzOffset=
//
// Every request needs `X-App-Key: <APP_KEY>`.

import { ApiError, APEX_PLATFORMS, fetchApexPlayer } from "./apex.js";
import {
  VALORANT_PLATFORMS,
  VALORANT_REGIONS,
  fetchValorantHistory,
  fetchValorantMatch,
  fetchValorantMatchDetails,
  fetchValorantPlayer,
  valorantTierIcon,
} from "./valorant.js";
import {
  LIVE_ACTIVITY_MAX_MS,
  endIdleSessions,
  endLiveActivity,
  registerLiveActivity,
  subscribeLiveStart,
  unsubscribeLiveStart,
} from "./live.js";
import { registerDevice, unregisterDevice } from "./notify.js";
import { currentPeriod } from "./periods.js";
import { claimPoll, getApexMaps, getApexPredator, pollDue, pollPlayer, rankLabel } from "./poller.js";
import { fetchPremierTeam } from "./premier.js";
import { notifyWrapped } from "./wrapped.js";
import { LOL_QUEUES, LOL_SERVERS, fetchLolMatchRaw, fetchLolPlayer, normalizeLolMatch } from "./lol.js";
import {
  fetchFaceitMatch,
  fetchFaceitProfile,
  fetchFaceitProfileBySteam,
  fetchLeetifyMatch,
  fetchLeetifyProfile,
  resolveSteam,
} from "./cs2.js";
import { getApexSeason } from "./seasons.js";
import { characterStats, hasTag, latestSession, mapStats, periodStats, summarize } from "./stats.js";

const DAY = 86_400_000;
// An app/widget asking for data more than this long after the last poll triggers a live poll.
const REFRESH_AFTER_MS = 20_000;

const json = (body, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" },
  });

const fail = (status, message) => json({ error: message }, status);

export default {
  async fetch(request, env, ctx) {
    try {
      return await route(request, env, ctx);
    } catch (err) {
      if (err instanceof ApiError) return fail(err.status, err.message);
      console.error(err);
      return fail(500, "Internal error");
    }
  },

  async scheduled(controller, env, ctx) {
    ctx.waitUntil(pollDue(env, controller.scheduledTime).then((counts) => console.log("polled", counts)));
    // Every minute: Live Activity sessions should end on time (it's only a read when none are idle).
    ctx.waitUntil(endIdleSessions(env, controller.scheduledTime).catch((err) => console.error("ending sessions failed", err)));
    // Every 15 minutes: housekeeping nobody sees. Expired searches are never served (reads check
    // the expiry) and activities older than 12 hours are never pushed to.
    if (isTidyMinute(controller.scheduledTime)) {
      // "Your Wrapped is ready", in the last week of a split/act.
      ctx.waitUntil(notifyWrapped(env, controller.scheduledTime).catch((err) => console.error("wrapped notifications failed", err)));
      ctx.waitUntil(
        env.DB.prepare("DELETE FROM cache WHERE (key LIKE 'search:%' OR key LIKE 'match:%' OR key LIKE 'premier:%' OR key LIKE 'cs2:%') AND expires_at < ?")
          .bind(controller.scheduledTime)
          .run(),
      );
      ctx.waitUntil(
        env.DB.prepare("DELETE FROM live_activities WHERE started_at < ?")
          .bind(controller.scheduledTime - LIVE_ACTIVITY_MAX_MS)
          .run(),
      );
    }
  },
};

async function route(request, env, ctx) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);

  if (url.pathname === "/v1/health") return json({ ok: true });
  if (env.APP_KEY && request.headers.get("x-app-key") !== env.APP_KEY) return fail(401, "Bad app key");

  if (parts[0] !== "v1") return fail(404, "Not found");
  if (parts[1] === "apex" && parts[2] === "season" && request.method === "GET") {
    return json(await getApexSeason(env));
  }
  if (parts[1] === "apex" && parts[2] === "maps" && request.method === "GET") {
    return json(await getApexMaps(env));
  }
  if (parts[1] === "valorant" && parts[2] === "matches" && parts[3] && parts.length === 4 && request.method === "GET") {
    return valorantMatch(env, parts[3], url);
  }
  if (parts[1] === "lol" && parts[2] === "matches" && parts[3] && parts.length === 4 && request.method === "GET") {
    return lolMatch(env, parts[3], url);
  }
  if (parts[1] === "cs2" && request.method === "GET") return cs2(env, parts, url);
  if (parts[1] === "notifications") {
    if (parts.length === 2 && request.method === "POST") return registerNotifications(request, env);
    if (parts.length === 3 && request.method === "DELETE") {
      await unregisterDevice(env, parts[2]);
      return json({ ok: true });
    }
    return fail(404, "Not found");
  }
  if (parts[1] === "live" && parts[2] === "subscribe") {
    if (parts.length === 3 && request.method === "POST") {
      const result = await subscribeLiveStart(env, await request.json().catch(() => null));
      return result.error ? fail(400, result.error) : json(result);
    }
    if (parts.length === 4 && request.method === "DELETE") {
      await unsubscribeLiveStart(env, parts[3]);
      return json({ ok: true });
    }
    return fail(404, "Not found");
  }
  if (parts[1] === "search" && parts.length === 2 && request.method === "GET") return search(env, url);
  if (parts[1] === "premier" && parts.length === 2 && request.method === "GET") return premierTeam(env, url);
  if (parts[1] === "leaderboard" && parts.length === 2 && request.method === "POST") return leaderboard(request, env);
  if (parts[1] !== "players") return fail(404, "Not found");

  if (parts.length === 2 && request.method === "POST") return createPlayer(request, env);

  const player = parts[2]
    ? await env.DB.prepare("SELECT * FROM players WHERE id = ?").bind(parts[2]).first()
    : null;
  if (!player) return fail(404, "Unknown player");

  if (parts.length === 3 && request.method === "DELETE") {
    await env.DB.batch([
      env.DB.prepare("DELETE FROM live_activities WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM live_subscriptions WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM live_sessions WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM follows WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM goals WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM matches WHERE player_id = ?").bind(player.id),
      env.DB.prepare("DELETE FROM players WHERE id = ?").bind(player.id),
    ]);
    return json({ ok: true });
  }
  if (parts[3] === "live-activity") {
    if (parts.length === 4 && request.method === "POST") {
      const result = await registerLiveActivity(env, player, await request.json().catch(() => null));
      return result.error ? fail(400, result.error) : json(result, 201);
    }
    if (parts.length === 5 && request.method === "DELETE") {
      await endLiveActivity(env, player, parts[4]);
      return json({ ok: true });
    }
    return fail(404, "Not found");
  }
  if (request.method !== "GET" || parts.length > 4 || (parts[3] && !["widget", "history", "breakdown", "games"].includes(parts[3]))) {
    return fail(404, "Not found");
  }

  const now = Date.now();
  const widget = parts[3] === "widget";
  const tzOffset = clamp(Number(url.searchParams.get("tzOffset")) || 0, -14 * 60, 14 * 60);
  if (parts[3] === "history") return history(env, player, url, { now, tzOffset });
  if (parts[3] === "breakdown") return breakdown(env, player);
  if (parts[3] === "games") return gamesOn(env, player, url, { now });
  const days = widget ? 7 : clamp(Number(url.searchParams.get("days")) || 14, 1, 60);

  // Opening the app or a widget refreshing keeps the player "active" for the poller, and gets
  // a live poll if the cron hasn't looked at them in the last few seconds.
  let fresh = player;
  const wantsRefresh = url.searchParams.get("refresh") === "1" || widget;
  // If another request (or the cron) is already polling them, use what's stored.
  if (wantsRefresh && now - (player.last_polled_at ?? 0) > REFRESH_AFTER_MS && (await claimPoll(env, player, now))) {
    fresh = await pollPlayer(env, player).catch(() => player);
  }
  ctx.waitUntil(
    env.DB.prepare("UPDATE players SET last_opened_at = ?, next_poll_at = MIN(next_poll_at, ?) WHERE id = ?")
      .bind(now, now + 60_000, player.id)
      .run(),
  );

  const rows = (
    await env.DB.prepare(
      "SELECT ts, delta, score_after, kind, detail FROM matches WHERE player_id = ? AND ts >= ? ORDER BY ts DESC",
    )
      .bind(player.id, now - (days + 1) * DAY)
      .all()
  ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }));

  const state = fresh.state ? JSON.parse(fresh.state) : null;
  const season = fresh.game === "apex" ? await getApexSeason(env, now) : null;
  const stats = summarize(rows, fresh.score, { tzOffset, days, now });
  const base = {
    player: publicPlayer(fresh, state),
    score: fresh.score,
    rank: state?.rank
      ? { ...state.rank, image: state.rank.image ?? (fresh.game === "valorant" ? valorantTierIcon(state.rank.tier) : null) }
      : null,
    rankLabel: rankLabel(fresh.game, state),
    status: state?.status ?? null,
    today: stats.today,
    history: stats.history,
    polledAt: fresh.last_polled_at,
    lastChangeAt: fresh.last_change_at,
    error: fresh.error,
    season,
    serverTime: now,
  };
  // The match list isn't tied to the stats window: the app scrolls back through the last 100.
  const recent = (
    await env.DB.prepare(
      "SELECT ts, delta, score_after, kind, detail, external_id FROM matches WHERE player_id = ? ORDER BY ts DESC LIMIT ?",
    )
      // The widget shows 5, but needs enough to cover the last session.
      .bind(player.id, widget ? 50 : 100)
      .all()
  ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }));
  const matches = (limit) =>
    recent.slice(0, limit).map((row) => ({
      matchId: row.external_id ?? null,
      ts: row.ts,
      delta: row.delta,
      scoreAfter: row.score_after,
      kind: row.kind,
      ...row.detail,
    }));
  if (widget) {
    // The Rank Goal widget counts down to the end of the split / act, for every game.
    const period = await currentPeriod(env, fresh.game, now, season).catch(() => null);
    return json({
      ...base,
      matches: matches(5),
      session: latestSession(recent, fresh.game, now),
      period: period?.end && period.kind !== "recent" ? { kind: period.kind, end: period.end } : null,
    });
  }

  // Split/act recap and records, plus the one before it for a couple of weeks after a reset.
  const period = await currentPeriod(env, fresh.game, now, season).catch(() => null);
  const since = Math.min(period?.start ?? now, period?.previous?.start ?? Infinity);
  const periodRows = period
    ? (
        await env.DB.prepare(
          "SELECT ts, delta, score_after, kind, detail FROM matches WHERE player_id = ? AND ts >= ? ORDER BY ts",
        )
          .bind(player.id, since)
          .all()
      ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }))
    : [];
  const inCurrent = periodRows.filter((m) => m.ts >= period?.start);
  const prev = period?.previous;
  const inPrevious = prev ? periodRows.filter((m) => m.ts >= prev.start && m.ts < (prev.end ?? period.start)) : [];
  const split = period ? { kind: period.kind, name: period.name, start: period.start, end: period.end, ...periodStats(inCurrent, { tzOffset, game: fresh.game }) } : null;
  const previousSplit =
    prev && now - period.start < 14 * DAY && inPrevious.some((m) => m.kind === "match")
      ? { kind: period.kind, name: prev.name, start: prev.start, end: prev.end, ...periodStats(inPrevious, { tzOffset, game: fresh.game }) }
      : null;
  const predator = fresh.game === "apex" ? (await getApexPredator(env, now))?.[fresh.platform] ?? null : null;

  return json({
    ...base,
    level: state?.level ?? null,
    banner: state?.banner ?? null,
    // Both cover the current split/act (the last 14 days until it has games), so they add up the same.
    maps: mapStats(inCurrent.length ? inCurrent : rows),
    characters: characterStats(inCurrent.length ? inCurrent : rows),
    split,
    previousSplit,
    predator,
    matches: matches(100),
    nextPollAt: fresh.next_poll_at,
  });
}

/** By Legend/Agent and By Map over every game since the account was linked (the "All" option). */
async function breakdown(env, player) {
  const rows = (
    await env.DB.prepare("SELECT delta, kind, detail FROM matches WHERE player_id = ? AND kind = 'match'")
      .bind(player.id)
      .all()
  ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }));
  return json({ games: rows.length, maps: mapStats(rows), characters: characterStats(rows) });
}

/**
 * Every game on one legend/agent (`by=character`) or map (`by=map`), newest first: what's behind
 * a By Legend / By Map row. `range=split` matches the card: the current split/act, or the last
 * 14 days before it has any games.
 */
async function gamesOn(env, player, url, { now }) {
  const by = url.searchParams.get("by") === "map" ? "map" : "character";
  const name = url.searchParams.get("name") ?? "";
  const load = async (since) =>
    (
      await env.DB.prepare(
        "SELECT ts, delta, score_after, kind, detail, external_id FROM matches WHERE player_id = ? AND kind = 'match' AND ts >= ? ORDER BY ts DESC",
      )
        .bind(player.id, since)
        .all()
    ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }));

  let rows;
  if (url.searchParams.get("range") === "all") rows = await load(0);
  else {
    const season = player.game === "apex" ? await getApexSeason(env, now) : null;
    const period = await currentPeriod(env, player.game, now, season).catch(() => null);
    rows = period?.start ? await load(period.start) : [];
    if (rows.length === 0) rows = await load(now - 15 * DAY);
  }
  const matchesOn = (m) => (by === "map" ? m.detail.map : m.detail.legend ?? m.detail.agent ?? m.detail.champion) === name;
  const games = rows.filter(matchesOn).slice(0, 500);
  return json({
    by,
    name,
    matches: games.map((row) => ({
      matchId: row.external_id ?? null,
      ts: row.ts,
      delta: row.delta,
      scoreAfter: row.score_after,
      kind: row.kind,
      ...row.detail,
    })),
  });
}

/** Daily scores for the climb chart. `days=0` means everything since the account was linked. */
async function history(env, player, url, { now, tzOffset }) {
  const requested = Number(url.searchParams.get("days"));
  const sinceLinked = Math.floor((now - player.created_at) / DAY) + 1; // + today
  const days = clamp(requested > 0 ? requested : Math.max(sinceLinked, 7), 1, 3650);
  const rows = (
    await env.DB.prepare("SELECT ts, delta, score_after, kind FROM matches WHERE player_id = ? AND ts >= ?")
      .bind(player.id, now - (days + 1) * DAY)
      .all()
  ).results;
  return json({ days, history: summarize(rows, player.score, { tzOffset, days, now }).history });
}

async function createPlayer(request, env) {
  const body = await request.json().catch(() => null);
  if (!body) return fail(400, "Expected JSON body");
  const found = await resolvePlayer(env, body, { opened: true });
  if (found.error) return fail(found.status, found.error);
  // First poll stores the snapshot (and for VALORANT backfills recent ranked games).
  const player = await pollPlayer(env, found.player).catch(() => found.player);
  const state = player.state ? JSON.parse(player.state) : null;
  return json({ player: publicPlayer(player, state), rankLabel: rankLabel(player.game, state), score: player.score }, 201);
}

/**
 * Finds the players row for {game, name, tag?, platform, region?, uid?}, creating it (after
 * checking the account exists) if nobody tracks it yet. `opened` marks it as someone's own
 * account; favourites-only players are checked less often.
 */
async function resolvePlayer(env, body, { opened }) {
  const game = body.game;
  const name = String(body.name ?? "").trim();
  // Apex names aren't unique, so a uid is the only way to be sure which account gets linked.
  const uid = game === "apex" ? String(body.uid ?? "").trim() : "";
  if (!name && !uid) return { status: 400, error: "name is required" };

  let key;
  if (game === "apex") {
    const platform = String(body.platform ?? "PC").toUpperCase();
    if (!APEX_PLATFORMS.includes(platform)) return { status: 400, error: `platform must be one of ${APEX_PLATFORMS}` };
    key = { game, platform, region: "", name, tag: "" };
  } else if (game === "valorant") {
    const tag = String(body.tag ?? "").trim().replace(/^#/, "");
    const region = String(body.region ?? "eu").toLowerCase();
    const platform = String(body.platform ?? "pc").toLowerCase();
    if (!tag) return { status: 400, error: "tag is required" };
    if (!VALORANT_REGIONS.includes(region)) return { status: 400, error: `region must be one of ${VALORANT_REGIONS}` };
    if (!VALORANT_PLATFORMS.includes(platform)) return { status: 400, error: `platform must be one of ${VALORANT_PLATFORMS}` };
    key = { game, platform, region, name, tag };
  } else if (game === "lol") {
    const tag = String(body.tag ?? "").trim().replace(/^#/, "");
    const region = String(body.region ?? "euw1").toLowerCase();
    if (!tag) return { status: 400, error: "tag is required" };
    const queue = String(body.platform ?? "solo").toLowerCase();
    if (!LOL_SERVERS.includes(region)) return { status: 400, error: `region must be one of ${LOL_SERVERS}` };
    if (!LOL_QUEUES[queue]) return { status: 400, error: `platform must be one of ${Object.keys(LOL_QUEUES)}` };
    key = { game, platform: queue, region, name, tag };
  } else {
    return { status: 400, error: "game must be apex, valorant or lol" };
  }
  const byKey = (k) =>
    env.DB.prepare("SELECT * FROM players WHERE game = ? AND platform = ? AND region = ? AND name = ? AND tag = ?")
      .bind(k.game, k.platform, k.region, k.name.toLowerCase(), k.tag.toLowerCase())
      .first();

  // Already tracked under this name: no API call needed.
  if (!uid) {
    const existing = await byKey(key);
    if (existing) return { player: existing };
  }

  const snapshot = game === "apex"
    ? await fetchApexPlayer(env, { name, platform: key.platform, uid: uid || undefined })
    : game === "lol"
      ? await fetchLolPlayer(env, { name: key.name, tag: key.tag, server: key.region, queue: key.platform })
      : await fetchValorantPlayer(env, key);
  if (uid) key.name = snapshot.name ?? uid;
  // VALORANT: store the region the account actually plays in, so polls go straight there.
  if (game === "valorant" && snapshot.region) key.region = snapshot.region;

  const now = Date.now();
  const lower = { ...key, name: key.name.toLowerCase(), tag: key.tag.toLowerCase() };
  let player = uid
    ? await env.DB.prepare("SELECT * FROM players WHERE game = ? AND platform = ? AND external_id = ?")
        .bind(lower.game, lower.platform, snapshot.externalId)
        .first()
    : null;
  if (!player) {
    player = await byKey(lower);
    // Same name, different account: don't hand back someone else's history.
    if (player && uid && player.external_id && player.external_id !== snapshot.externalId) {
      return { status: 409, error: `"${key.name}" is already linked to a different account` };
    }
  }
  // The same account under another name: Apex answers to both the EA name (m4jg44rd) and the
  // in-game name (meeji), VALORANT accounts get renamed. One account, one row, one history.
  if (!player && snapshot.externalId) {
    player = await env.DB.prepare(
      "SELECT * FROM players WHERE game = ? AND platform = ? AND external_id = ? ORDER BY last_opened_at DESC LIMIT 1",
    )
      .bind(lower.game, lower.platform, snapshot.externalId)
      .first();
  }

  if (!player) {
    const id = crypto.randomUUID();
    // OR IGNORE: a second request for the same new account (a double tap) lands here too.
    await env.DB.prepare(
      `INSERT OR IGNORE INTO players (id, game, name, tag, platform, region, external_id, last_opened_at, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
      .bind(id, lower.game, lower.name, lower.tag, lower.platform, lower.region, snapshot.externalId, opened ? now : 0, now)
      .run();
    player = (await env.DB.prepare("SELECT * FROM players WHERE id = ?").bind(id).first()) ?? (await byKey(lower));
  }
  return { player };
}

/**
 * A phone's push token and its favourites, as search queries. Unknown players are looked up
 * (and from then on checked every 5 minutes) so the phone can be told about their grind.
 */
async function registerNotifications(request, env) {
  const body = await request.json().catch(() => null);
  if (!body) return fail(400, "Expected JSON body");
  const follows = (Array.isArray(body.follows) ? body.follows : []).slice(0, MAX_FOLLOWS);
  const ids = [];
  const missing = [];
  for (const follow of follows) {
    const found = await resolvePlayer(env, follow, { opened: false }).catch((err) => ({ error: err.message }));
    if (found.error) {
      missing.push({ ...follow, error: found.error });
      continue;
    }
    // Brand new to the worker: take a baseline now so the first real change is news.
    if (!found.player.state) await pollPlayer(env, found.player).catch(() => null);
    ids.push(found.player.id);
  }
  const result = await registerDevice(env, {
    token: body.token,
    sandbox: body.sandbox,
    players: [...new Set(ids)],
    goals: (Array.isArray(body.goals) ? body.goals : []).slice(0, 4),
    accounts: Array.isArray(body.accounts) ? body.accounts : [],
  });
  return result.error ? fail(400, result.error) : json({ ...result, missing });
}

// A finished match never changes, so its scoreboard is kept for a week.
const MATCH_CACHE_MS = 7 * DAY;

/** Scoreboard for one VALORANT match: every player's agent, rank and stats. */
async function valorantMatch(env, matchId, url) {
  if (!/^[0-9a-f-]{36}$/i.test(matchId)) return fail(400, "Bad match id");
  const region = String(url.searchParams.get("region") ?? "eu").toLowerCase();
  if (!VALORANT_REGIONS.includes(region)) return fail(400, `region must be one of ${VALORANT_REGIONS}`);
  const key = `match:valorant:${matchId.toLowerCase()}`;
  const now = Date.now();
  const cached = await env.DB.prepare("SELECT value, expires_at FROM cache WHERE key = ?").bind(key).first();
  if (cached && cached.expires_at > now) return json(JSON.parse(cached.value));

  const match = await fetchValorantMatch(env, { region, matchId });
  await env.DB.prepare("INSERT OR REPLACE INTO cache (key, value, expires_at) VALUES (?, ?, ?)")
    .bind(key, JSON.stringify(match), now + MATCH_CACHE_MS)
    .run();
  return json(match);
}

/** One LOL match's scoreboard, cached like VALORANT's (a finished match never changes). */
async function lolMatch(env, matchId, url) {
  if (!/^[A-Z0-9]{2,5}_\d{5,15}$/.test(matchId)) return fail(400, "Bad match id");
  const server = String(url.searchParams.get("server") ?? url.searchParams.get("region") ?? "euw1").toLowerCase();
  if (!LOL_SERVERS.includes(server)) return fail(400, `server must be one of ${LOL_SERVERS}`);
  const key = `match:lol:${matchId}`;
  const now = Date.now();
  const cached = await env.DB.prepare("SELECT value, expires_at FROM cache WHERE key = ?").bind(key).first();
  if (cached && cached.expires_at > now) return json(JSON.parse(cached.value));

  const match = normalizeLolMatch(await fetchLolMatchRaw(env, { server, matchId }));
  await env.DB.prepare("INSERT OR REPLACE INTO cache (key, value, expires_at) VALUES (?, ?, ?)")
    .bind(key, JSON.stringify(match), now + MATCH_CACHE_MS)
    .run();
  return json(match);
}

// CS2 is looked up live, never stored: Leetify's guidelines allow caching for at most 8 hours.
const CS2_PROFILE_MS = 10 * 60_000;
const CS2_LEETIFY_MATCH_MS = 6 * 60 * 60_000;
const CS2_FACEIT_MATCH_MS = 7 * DAY;

/** Serves `load()` from the cache table while it's fresh, else loads and caches it. */
async function cachedJson(env, key, ttl, load) {
  const now = Date.now();
  const hit = await env.DB.prepare("SELECT value, expires_at FROM cache WHERE key = ?").bind(key).first();
  if (hit && hit.expires_at > now) return JSON.parse(hit.value);
  const value = await load();
  await env.DB.prepare("INSERT OR REPLACE INTO cache (key, value, expires_at) VALUES (?, ?, ?)")
    .bind(key, JSON.stringify(value), now + ttl)
    .run();
  return value;
}

/**
 * One CS2 player from whatever was typed: a Steam link / ID (-> Leetify, and FACEIT by that
 * Steam account) or a FACEIT nickname (-> FACEIT, and Leetify by the Steam account FACEIT has).
 * Either side may be missing; it's only an error when neither is found.
 */
async function cs2Player(env, input) {
  const q = String(input ?? "").trim();
  if (!q) throw new ApiError("Enter a Steam link, Steam ID or FACEIT nickname.", { status: 400, retryable: false });
  const failures = [];
  // A side that isn't there is null; a side that couldn't be reached is null too, noted in failures.
  const soft = (name) => (err) => {
    if (!(err instanceof ApiError)) throw err;
    if (err.status !== 404) failures.push({ name, err });
    return null;
  };
  const leetifyFor = (who) =>
    cachedJson(env, `cs2:leetify:${who.steam64 ?? who.leetifyId}`, CS2_PROFILE_MS, () => fetchLeetifyProfile(env, who)).catch(soft("Leetify"));
  const faceitBySteam = (steam64) =>
    cachedJson(env, `cs2:faceit:steam:${steam64}`, CS2_PROFILE_MS, () => fetchFaceitProfileBySteam(env, steam64)).catch(soft("FACEIT"));

  let premier = null;
  let faceit = null;
  const steamLike = /7656\d{13}|steamcommunity\.com|leetify\.com/i.test(q);
  const bySteam = async (who) => {
    [premier, faceit] = await Promise.all([leetifyFor(who), who.steam64 ? faceitBySteam(who.steam64) : null]);
    // A Leetify link: FACEIT through the Steam ID Leetify has.
    if (!faceit && !who.steam64 && premier?.steam64) faceit = await faceitBySteam(premier.steam64);
  };
  if (steamLike) {
    await bySteam(await resolveSteam(q));
  } else {
    // A FACEIT nickname (or link) first; FACEIT knows their Steam account, which finds Leetify.
    faceit = await cachedJson(env, `cs2:faceit:${q.toLowerCase()}`, CS2_PROFILE_MS, () => fetchFaceitProfile(env, q)).catch(soft("FACEIT"));
    if (faceit?.steam64) premier = await leetifyFor({ steam64: faceit.steam64 });
    // Not on FACEIT: maybe a Steam custom URL name.
    else if (!faceit && !/faceit\.com\//i.test(q)) {
      const who = await resolveSteam(q).catch(() => null);
      if (who) await bySteam(who);
    }
  }
  if (!premier && !faceit) {
    const failed = failures[0];
    if (failed) {
      throw new ApiError(
        failed.err.status === 429 ? "Too many lookups right now. Try again in a minute." : `Couldn't reach ${failed.name} right now. Try again in a minute.`,
        { status: failed.err.status === 429 ? 429 : 502 },
      );
    }
    throw new ApiError("Couldn't find that player on Leetify or FACEIT. Check the link or nickname.", { status: 404, retryable: false });
  }
  return { premier, faceit };
}

/** CS2 profiles and scoreboards from Leetify and FACEIT. */
async function cs2(env, parts, url) {
  const [, , source, sub, id] = parts;
  try {
    if (source === "player" && !sub) return json(await cs2Player(env, url.searchParams.get("q")));
    if (source === "leetify" && !sub) {
      const who = await resolveSteam(url.searchParams.get("q"));
      const key = `cs2:leetify:${who.steam64 ?? who.leetifyId}`;
      return json(await cachedJson(env, key, CS2_PROFILE_MS, () => fetchLeetifyProfile(env, who)));
    }
    if (source === "leetify" && sub === "matches" && id) {
      return json(await cachedJson(env, `cs2:leetify:match:${id}`, CS2_LEETIFY_MATCH_MS, () => fetchLeetifyMatch(env, id)));
    }
    if (source === "faceit" && !sub) {
      const q = String(url.searchParams.get("q") ?? "").trim();
      return json(await cachedJson(env, `cs2:faceit:${q.toLowerCase()}`, CS2_PROFILE_MS, () => fetchFaceitProfile(env, q)));
    }
    if (source === "faceit" && sub === "matches" && id) {
      return json(await cachedJson(env, `cs2:faceit:match:${id}`, CS2_FACEIT_MATCH_MS, () => fetchFaceitMatch(env, id)));
    }
  } catch (err) {
    if (!(err instanceof ApiError)) throw err;
    const name = source === "faceit" ? "FACEIT" : "Leetify";
    if (err.status === 400) return fail(400, err.message);
    if (err.status === 404) {
      return fail(404, sub ? "Couldn't find that match." : err.message.startsWith("Couldn't") ? err.message : `${name} has no data for that player.`);
    }
    console.error("cs2 lookup failed", source, err.status, err.message);
    if (source === "player") return fail(err.status === 429 ? 429 : 502, err.message);
    return fail(err.status === 429 ? 429 : 502, err.status === 429 ? "Too many lookups right now. Try again in a minute." : `Couldn't reach ${name} right now. Try again in a minute.`);
  }
  return fail(404, "Not found");
}

// Premier standings move a few times a week; a team page is cached for a few minutes.
const PREMIER_CACHE_MS = 5 * 60_000;

/** A Premier team: division, points, conference place, record, roster and league matches. */
async function premierTeam(env, url) {
  const name = String(url.searchParams.get("name") ?? "").trim();
  const tag = String(url.searchParams.get("tag") ?? "").trim().replace(/^#/, "");
  if (!name || !tag) return fail(400, "name and tag are required");
  const key = `premier:${name.toLowerCase()}:${tag.toLowerCase()}`;
  const now = Date.now();
  const cached = await env.DB.prepare("SELECT value, expires_at FROM cache WHERE key = ?").bind(key).first();
  if (cached && cached.expires_at > now) return json(JSON.parse(cached.value));

  let team;
  try {
    team = await fetchPremierTeam(env, { name, tag });
  } catch (err) {
    if (!(err instanceof ApiError)) throw err;
    if (err.status === 404) return fail(404, "Couldn't find that team. Check the name and tag.");
    console.error("premier lookup failed", err.status, err.message);
    return fail(
      err.status === 429 ? 429 : 502,
      err.status === 429 ? "Too many lookups right now. Try again in a minute." : "Couldn't load this team from Riot right now. Try again in a minute.",
    );
  }
  await env.DB.prepare("INSERT OR REPLACE INTO cache (key, value, expires_at) VALUES (?, ?, ?)")
    .bind(key, JSON.stringify(team), now + PREMIER_CACHE_MS)
    .run();
  return json(team);
}

// Favourites a phone can get notifications about.
const MAX_FOLLOWS = 20;

/**
 * You and your favourites in one game, ranked by points gained this week or this split/act.
 * Body: {game, range: "week" | "split", me: your playerId, players: [favourites, as searches]}.
 * Favourites are looked up like a search and kept tracked (at most one update a day each), so
 * their games keep being recorded.
 */
async function leaderboard(request, env) {
  const body = await request.json().catch(() => null);
  if (!body) return fail(400, "Expected JSON body");
  const game = body.game;
  if (!["apex", "valorant", "lol"].includes(game)) return fail(400, "game must be apex, valorant or lol");
  const now = Date.now();

  const me = typeof body.me === "string" ? body.me : null;
  const ids = new Set(me ? [me] : []);
  const missing = [];
  for (const q of (Array.isArray(body.players) ? body.players : []).filter((q) => q?.game === game).slice(0, MAX_FOLLOWS)) {
    const found = await resolvePlayer(env, q, { opened: false }).catch((err) => ({ error: err.message }));
    if (found.player) ids.add(found.player.id);
    else missing.push(q);
  }
  const list = [...ids];
  if (list.length === 0) return json({ game, range: body.range === "split" ? "split" : "week", rows: [], missing });
  const marks = list.map(() => "?").join(",");
  await env.DB.prepare(
    `UPDATE players SET last_searched_at = ? WHERE id IN (${marks}) AND (last_searched_at IS NULL OR last_searched_at < ?)`,
  )
    .bind(now, ...list, now - DAY)
    .run();

  const range = body.range === "split" ? "split" : "week";
  const period = range === "split" ? await currentPeriod(env, game, now).catch(() => null) : null;
  const since = range === "split" ? period?.start ?? now - 90 * DAY : now - 7 * DAY;

  const players = (await env.DB.prepare(`SELECT * FROM players WHERE id IN (${marks})`).bind(...list).all()).results;
  const games = (
    await env.DB.prepare(`SELECT player_id, delta, detail FROM matches WHERE player_id IN (${marks}) AND kind = 'match' AND ts >= ?`)
      .bind(...list, since)
      .all()
  ).results;
  const totals = new Map(list.map((id) => [id, { delta: 0, games: 0, wins: 0 }]));
  for (const m of games) {
    const t = totals.get(m.player_id);
    const detail = m.detail ? JSON.parse(m.detail) : {};
    t.delta += m.delta;
    t.games += 1;
    if (detail.won ?? m.delta > 0) t.wins += 1;
  }

  const rows = players
    .map((p) => {
      const state = p.state ? JSON.parse(p.state) : null;
      const t = totals.get(p.id);
      return {
        playerId: p.id,
        me: p.id === me,
        name: state?.name ?? p.name,
        tag: hasTag(game) ? state?.tag ?? p.tag : null,
        // What to look them up by. The shown name can differ (an Apex display name vs the account
        // name), and searching the display name can find someone else.
        lookup: { name: p.name, tag: hasTag(game) ? p.tag : null },
        platform: p.platform,
        region: p.region || null,
        rank: rankLabel(game, state),
        image: state?.rank?.image ?? (game === "valorant" ? valorantTierIcon(state?.rank?.tier) : null),
        score: p.score,
        delta: t.delta,
        games: t.games,
        wins: t.wins,
        losses: t.games - t.wins,
      };
    })
    .sort((a, b) => b.delta - a.delta || (b.score ?? 0) - (a.score ?? 0));
  return json({ game, range, since, period: period?.name ?? null, rows, missing });
}

// Searches hit the game APIs directly, so repeat lookups of the same player are cached briefly.
const SEARCH_CACHE_MS = 60_000;

/**
 * A player page for anyone, without linking them. Shaped like the summary so the app can reuse
 * its dashboard. If someone already tracks this account, their recorded matches fill it in;
 * otherwise Apex shows the live rank only, and VALORANT builds it from HenrikDev's recent games.
 */
async function search(env, url) {
  const q = (key) => String(url.searchParams.get(key) ?? "").trim();
  const game = q("game");
  const name = q("name");
  const tzOffset = clamp(Number(url.searchParams.get("tzOffset")) || 0, -14 * 60, 14 * 60);
  if (!name) return fail(400, "name is required");

  let account;
  if (game === "apex") {
    const platform = (q("platform") || "PC").toUpperCase();
    if (!APEX_PLATFORMS.includes(platform)) return fail(400, `platform must be one of ${APEX_PLATFORMS}`);
    account = { game, platform, region: "", name, tag: "" };
  } else if (game === "valorant") {
    const tag = q("tag").replace(/^#/, "");
    const region = (q("region") || "eu").toLowerCase();
    const platform = (q("platform") || "pc").toLowerCase();
    if (!tag) return fail(400, "tag is required");
    if (!VALORANT_REGIONS.includes(region)) return fail(400, `region must be one of ${VALORANT_REGIONS}`);
    if (!VALORANT_PLATFORMS.includes(platform)) return fail(400, `platform must be one of ${VALORANT_PLATFORMS}`);
    account = { game, platform, region, name, tag };
  } else if (game === "lol") {
    const tag = q("tag").replace(/^#/, "");
    const server = (q("region") || "euw1").toLowerCase();
    if (!tag) return fail(400, "tag is required");
    const queue = (q("platform") || "solo").toLowerCase();
    if (!LOL_SERVERS.includes(server)) return fail(400, `region must be one of ${LOL_SERVERS}`);
    if (!LOL_QUEUES[queue]) return fail(400, `platform must be one of ${Object.keys(LOL_QUEUES)}`);
    account = { game, platform: queue, region: server, name, tag };
  } else {
    return fail(400, "game must be apex, valorant or lol");
  }

  const now = Date.now();
  const cacheKey = `search:${[game, account.platform, account.region, name, account.tag].join(":").toLowerCase()}:${tzOffset}`;
  const cached = await env.DB.prepare("SELECT value, expires_at FROM cache WHERE key = ?").bind(cacheKey).first();
  if (cached && cached.expires_at > now) return json({ ...JSON.parse(cached.value), serverTime: now });

  let state;
  try {
    state = game === "apex"
      ? await fetchApexPlayer(env, account)
      : game === "lol"
        ? await fetchLolPlayer(env, { name: account.name, tag: account.tag, server: account.region, queue: account.platform })
        : await fetchValorantPlayer(env, account, { allowUnrated: true });
  } catch (err) {
    // The upstream API's own wording ("Not able to fetch needed resource...") means nothing to
    // players; 404 keeps its "couldn't find" meaning in the app.
    if (!(err instanceof ApiError) || err.status === 404) throw err;
    console.error("search failed", game, err.status, err.message);
    return fail(
      err.status === 429 ? 429 : 502,
      err.status === 429
        ? "Too many lookups right now. Try again in a minute."
        : `Couldn't load this player from ${game === "apex" ? "Apex" : "Riot"} right now. Try again in a minute.`,
    );
  }
  // VALORANT: the region the account actually plays in (it may not be the one picked).
  if (state.region) account.region = state.region;

  // Someone tracks this account already: use what the poller has recorded.
  const tracked = state.externalId
    ? await env.DB.prepare("SELECT id FROM players WHERE game = ? AND platform = ? AND external_id = ? ORDER BY last_opened_at DESC LIMIT 1")
        .bind(game, account.platform, state.externalId)
        .first()
    : null;
  // Searching tracks them from now on (SEARCH_TRACK_DAYS after the last search), so the next look
  // has their games, even on Apex, which keeps no match history. Unrated players have no score to
  // follow.
  if (state.score != null) {
    await trackSearched(env, tracked, account, state, now).catch((err) => console.error("search tracking failed", err));
  }

  let rows = tracked
    ? (
        await env.DB.prepare(
          "SELECT ts, delta, score_after, kind, detail, external_id FROM matches WHERE player_id = ? ORDER BY ts DESC LIMIT 100",
        )
          .bind(tracked.id)
          .all()
      ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }))
    : [];

  if (!tracked && game === "valorant") {
    const full = { ...account, name: state.name ?? name, tag: state.tag ?? account.tag };
    const [history, details] = await Promise.all([
      fetchValorantHistory(env, full).catch(() => []),
      fetchValorantMatchDetails(env, { ...full, puuid: state.externalId }).catch(() => ({})),
    ]);
    rows = history
      .filter((entry) => Number.isFinite(entry.ts))
      .map((entry) => ({
        ts: entry.ts,
        delta: entry.delta,
        score_after: Number.isFinite(entry.eloAfter) ? entry.eloAfter : state.score,
        kind: "match",
        external_id: entry.matchId,
        detail: { map: entry.map, rank: entry.tier, ...(details[entry.matchId] ?? {}) },
      }));
  }

  const stats = summarize(rows, state.score, { tzOffset, days: 14, now });
  const season = game === "apex" ? await getApexSeason(env, now).catch(() => null) : null;
  // By Legend/Agent and By Map: a tracked account counts every game this split/act (like its
  // owner's own page), not just the last 100 shown in the match list. "All" is fetched separately
  // with trackedId (/breakdown, /games).
  let statRows = rows;
  if (tracked) {
    const period = await currentPeriod(env, game, now, season).catch(() => null);
    if (period?.start) {
      const inPeriod = (
        await env.DB.prepare("SELECT ts, delta, kind, detail FROM matches WHERE player_id = ? AND kind = 'match' AND ts >= ?")
          .bind(tracked.id, period.start)
          .all()
      ).results.map((row) => ({ ...row, detail: row.detail ? JSON.parse(row.detail) : {} }));
      if (inPeriod.length) statRows = inPeriod;
    }
  }
  const body = {
    player: {
      id: null,
      game,
      name: state.name ?? name,
      tag: hasTag(game) ? state.tag ?? account.tag : null,
      platform: account.platform,
      region: account.region || null,
    },
    score: state.score,
    rank: state.rank,
    rankLabel: rankLabel(game, state),
    status: state.status ?? null,
    today: stats.today,
    // Without any recorded games the "climb" is just a flat line, so leave it out.
    history: rows.length ? stats.history : [],
    maps: mapStats(statRows),
    matches: rows.map((row) => ({
      matchId: row.external_id ?? null,
      ts: row.ts,
      delta: row.delta,
      scoreAfter: row.score_after,
      kind: row.kind,
      ...row.detail,
    })),
    characters: characterStats(statRows),
    predator: game === "apex" ? (await getApexPredator(env, now).catch(() => null))?.[account.platform] ?? null : null,
    level: state.level ?? null,
    banner: state.banner ?? null,
    season,
    tracked: Boolean(tracked),
    // Lets the app load every game for By Legend/Agent and By Map (breakdown, games).
    trackedId: tracked?.id ?? null,
    polledAt: now,
  };
  await env.DB.prepare("INSERT OR REPLACE INTO cache (key, value, expires_at) VALUES (?, ?, ?)")
    .bind(cacheKey, JSON.stringify(body), now + SEARCH_CACHE_MS)
    .run();
  return json({ ...body, serverTime: now });
}

/**
 * Marks a searched player for tracking: renews a known one, or adds a new one that the cron then
 * checks every few minutes (like a favourite) until SEARCH_TRACK_DAYS after the last search.
 */
async function trackSearched(env, tracked, account, state, now) {
  if (tracked) {
    await env.DB.prepare("UPDATE players SET last_searched_at = ? WHERE id = ?").bind(now, tracked.id).run();
    return;
  }
  const name = (state.name ?? account.name).toLowerCase();
  const tag = hasTag(account.game) ? (state.tag ?? account.tag).toLowerCase() : "";
  // OR IGNORE: the same name is already a player (another account with that name before, or a
  // search racing a link); then just renew that one.
  await env.DB.batch([
    env.DB.prepare(
      `INSERT OR IGNORE INTO players (id, game, name, tag, platform, region, external_id, last_opened_at, last_searched_at, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?, ?)`,
    ).bind(crypto.randomUUID(), account.game, name, tag, account.platform, account.region ?? "", state.externalId, now, now),
    env.DB.prepare(
      "UPDATE players SET last_searched_at = ? WHERE game = ? AND platform = ? AND region = ? AND name = ? AND tag = ?",
    ).bind(now, account.game, account.platform, account.region ?? "", name, tag),
  ]);
}

function publicPlayer(row, state) {
  return {
    id: row.id,
    game: row.game,
    name: state?.name ?? row.name,
    tag: hasTag(row.game) ? state?.tag ?? row.tag : null,
    platform: row.platform,
    region: row.region || null,
  };
}

const clamp = (value, min, max) => Math.min(max, Math.max(min, value));

/** The cron runs every minute; housekeeping only on :00, :15, :30 and :45. */
export const isTidyMinute = (time) => new Date(time).getUTCMinutes() % 15 === 0;
