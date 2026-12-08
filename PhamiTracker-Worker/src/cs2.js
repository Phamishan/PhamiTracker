// CS2 lookups: Premier and more from Leetify, Elo from FACEIT. Looked up live, never tracked:
// Leetify's developer guidelines forbid storing its data beyond caching (at most 8 hours), so
// CS2 players get a profile page but no history, sessions or Wrapped.
//
// Secrets: LEETIFY_API_KEY (leetify.com/app/developer; works without, with lower rate limits),
//          FACEIT_API_KEY (developers.faceit.com, a server-side key).

import { ApiError } from "./apex.js";

const LEETIFY = "https://api-public.cs-prod.leetify.com";
const FACEIT = "https://open.faceit.com/data/v4";

/** "de_mirage" -> "Mirage", "cs_office" -> "Office". */
export function mapName(raw) {
  if (!raw) return null;
  const name = String(raw).replace(/^(de|cs|ar|dz|gd)_/, "").replace(/_/g, " ");
  return name.replace(/\b\w/g, (c) => c.toUpperCase());
}

async function getJson(url, headers, what) {
  const res = await fetch(url, { headers, signal: AbortSignal.timeout(10_000) });
  const body = await res.json().catch(() => null);
  if (!res.ok) {
    throw new ApiError(body?.message ?? body?.errors?.[0]?.message ?? `${what} returned ${res.status}`, {
      status: res.status === 404 ? 404 : res.status === 429 ? 429 : 502,
      retryable: res.status !== 404,
    });
  }
  return body;
}

// ---------------------------------------------------------------- Steam IDs

/**
 * What the user typed or pasted -> {steam64} or {leetifyId}: a 17-digit Steam64 ID, a Steam
 * profile link (/profiles/<id> or a custom /id/<name> URL), a bare custom URL name, or a Leetify
 * profile link.
 */
export async function resolveSteam(input) {
  const q = String(input ?? "").trim();
  if (!q) throw new ApiError("Enter a Steam profile link or Steam ID.", { status: 400, retryable: false });
  const steam64 = q.match(/(?:^|\/profiles\/|\/profile\/)(7656\d{13})(?:\/|$|\?)/) ?? q.match(/^(7656\d{13})$/);
  if (steam64) return { steam64: steam64[1] };
  const leetifyId = q.match(/leetify\.com\/app\/profile\/([0-9a-f-]{36})/i);
  if (leetifyId) return { leetifyId: leetifyId[1] };
  const vanity = q.match(/steamcommunity\.com\/id\/([^/?#]+)/i)?.[1] ?? (/^[A-Za-z0-9_-]{2,32}$/.test(q) ? q : null);
  if (!vanity) throw new ApiError("That doesn't look like a Steam profile link or Steam ID.", { status: 400, retryable: false });
  // Steam's public profile XML has the Steam64 ID; no Steam API key needed.
  const res = await fetch(`https://steamcommunity.com/id/${encodeURIComponent(vanity)}/?xml=1`, { signal: AbortSignal.timeout(10_000) });
  const xml = await res.text();
  const id = xml.match(/<steamID64>(\d{17})<\/steamID64>/)?.[1];
  if (!id) throw new ApiError("Couldn't find that Steam profile.", { status: 404, retryable: false });
  return { steam64: id };
}

// ---------------------------------------------------------------- Leetify

function leetifyHeaders(env) {
  return env.LEETIFY_API_KEY ? { _leetify_key: env.LEETIFY_API_KEY } : {};
}

/** A Leetify profile (Premier, FACEIT, Wingman, ratings, recent matches). */
export async function fetchLeetifyProfile(env, { steam64, leetifyId }) {
  const query = steam64 ? `steam64_id=${steam64}` : `id=${encodeURIComponent(leetifyId)}`;
  const body = await getJson(`${LEETIFY}/v3/profile?${query}`, leetifyHeaders(env), "Leetify");
  return normalizeLeetifyProfile(body);
}

/** "premier" / "faceit" / "wingman" / "competitive" / "matchmaking" from Leetify's labels. */
/** Valve's rank types, which Leetify sends with matchmaking games (Premier is "matchmaking" + 11). */
const RANK_TYPES = { 11: "premier", 12: "competitive", 7: "wingman" };

export const kindOf = (rankType, dataSource) => {
  if (RANK_TYPES[Number(rankType)]) return RANK_TYPES[Number(rankType)];
  const s = `${rankType ?? ""} ${dataSource ?? ""}`.toLowerCase();
  if (s.includes("premier")) return "premier";
  if (s.includes("faceit")) return "faceit";
  if (s.includes("wingman")) return "wingman";
  if (s.includes("competitive")) return "competitive";
  return dataSource ? String(dataSource).toLowerCase() : null;
};

export function normalizeLeetifyProfile(p) {
  const ranks = p?.ranks ?? {};
  const steam64 = p?.steam64_id ?? null;
  return {
    source: "leetify",
    id: steam64 ?? p?.id ?? null,
    steam64,
    name: p?.name ?? "Player",
    avatar: null,
    url: steam64 ? `https://leetify.com/app/profile/${steam64}` : p?.id ? `https://leetify.com/app/profile/${p.id}` : "https://leetify.com/",
    privacy: p?.privacy_mode ?? null,
    winrate: p?.winrate ?? null,
    totalMatches: p?.total_matches ?? null,
    // The Premier page: the CS Rating and Wingman. FACEIT has its own source, and per-map
    // Competitive ranks aren't Premier.
    premier: ranks.premier ?? null,
    wingman: ranks.wingman ?? null,
    // Shown exactly as Leetify gives them (its guidelines: no renaming or rescaling).
    ratings: p?.rating
      ? {
          aim: p.rating.aim ?? null,
          positioning: p.rating.positioning ?? null,
          utility: p.rating.utility ?? null,
          clutch: p.rating.clutch ?? null,
          opening: p.rating.opening ?? null,
        }
      : null,
    // Only Premier matches (not Competitive, Wingman, FACEIT, HLTV or other platforms).
    matches: (p?.recent_matches ?? []).filter((m) => kindOf(m.rank_type, m.data_source) === "premier").map((m) => ({
      id: m.id,
      finishedAt: Date.parse(m.finished_at) || null,
      kind: kindOf(m.rank_type, m.data_source),
      dataSource: m.data_source ?? null,
      map: mapName(m.map_name),
      outcome: m.outcome ?? null,
      score: Array.isArray(m.score) ? m.score : null,
      // Pro (HLTV) and unranked matches come with rank 0: no rank.
      rank: m.rank > 0 ? m.rank : null,
      rankType: m.rank_type ?? null,
    })),
  };
}

/** One match from Leetify, as a scoreboard (shaped like match_detail.dart's). */
export async function fetchLeetifyMatch(env, id) {
  const m = await getJson(`${LEETIFY}/v2/matches/${encodeURIComponent(id)}`, leetifyHeaders(env), "Leetify");
  const scores = Object.fromEntries((m.team_scores ?? []).map((t) => [t.team_number, t.score]));
  const teams = Object.keys(scores).map(Number).sort();
  return {
    source: "leetify",
    id: m.id,
    map: mapName(m.map_name),
    // Only Premier matches are listed for Leetify profiles.
    mode: m.data_source === "matchmaking" ? "premier" : kindOf(null, m.data_source),
    startedAt: Date.parse(m.finished_at) || null,
    teams: teams.map((n) => {
      const other = teams.find((x) => x !== n);
      return { id: `Team ${n}`, won: scores[n] === scores[other] ? null : scores[n] > scores[other], roundsWon: scores[n], roundsLost: scores[other] ?? null };
    }),
    players: (m.stats ?? []).map((s) => ({
      id: s.steam64_id,
      name: s.name ?? "Player",
      team: `Team ${s.initial_team_number}`,
      kills: s.total_kills ?? 0,
      deaths: s.total_deaths ?? 0,
      assists: s.total_assists ?? 0,
      // Leetify's own "dpr" (damage per round), shown under that name.
      stat: s.dpr == null ? null : Math.round(s.dpr),
      mvps: s.mvps ?? null,
    })).sort((a, b) => b.kills - a.kills),
    statLabel: "DPR",
  };
}

// ---------------------------------------------------------------- FACEIT

function faceitHeaders(env) {
  if (!env.FACEIT_API_KEY) throw new ApiError("FACEIT_API_KEY is not set", { retryable: false });
  return { Authorization: `Bearer ${env.FACEIT_API_KEY}` };
}

const num = (v) => {
  const n = Number(String(v ?? "").replace(",", "."));
  return Number.isFinite(n) ? n : null;
};

/** A FACEIT nickname (or faceit.com profile link) -> profile with Elo, level and recent matches. */
export async function fetchFaceitProfile(env, input) {
  const nickname = String(input ?? "").trim().match(/faceit\.com\/[a-z-]+\/players\/([^/?#]+)/i)?.[1] ?? String(input ?? "").trim();
  if (!nickname) throw new ApiError("Enter a FACEIT nickname.", { status: 400, retryable: false });
  const headers = faceitHeaders(env);
  const player = await getJson(`${FACEIT}/players?nickname=${encodeURIComponent(nickname)}`, headers, "FACEIT")
    .catch(async (err) => {
      // The lookup wants the exact nickname, capitals included; search finds it ignoring case.
      if (err.status !== 404) throw err;
      const found = await getJson(`${FACEIT}/search/players?nickname=${encodeURIComponent(nickname)}&game=cs2&limit=20`, headers, "FACEIT");
      const exact = (found.items ?? []).find((p) => String(p.nickname).toLowerCase() === nickname.toLowerCase());
      if (!exact) throw new ApiError("Couldn't find that FACEIT player. Check the nickname.", { status: 404, retryable: false });
      return getJson(`${FACEIT}/players/${exact.player_id}`, headers, "FACEIT");
    });
  return faceitProfileOf(env, player);
}

/** The FACEIT profile for a Steam account (their CS2 game id), or null if they aren't on FACEIT. */
export async function fetchFaceitProfileBySteam(env, steam64) {
  const headers = faceitHeaders(env);
  const player = await getJson(`${FACEIT}/players?game=cs2&game_player_id=${encodeURIComponent(steam64)}`, headers, "FACEIT")
    .catch((err) => {
      if (err.status === 404) return null;
      throw err;
    });
  return player ? faceitProfileOf(env, player) : null;
}

/** A FACEIT player -> profile, with their recent history and per-match stats. */
async function faceitProfileOf(env, player) {
  const headers = faceitHeaders(env);
  const id = player.player_id;
  const [history, stats] = await Promise.all([
    getJson(`${FACEIT}/players/${id}/history?game=cs2&limit=20`, headers, "FACEIT").catch(() => null),
    getJson(`${FACEIT}/players/${id}/games/cs2/stats?limit=20`, headers, "FACEIT").catch(() => null),
  ]);
  return normalizeFaceitProfile(player, history, stats);
}

export function normalizeFaceitProfile(player, history, stats) {
  const cs2 = player?.games?.cs2 ?? {};
  // Per-match stats are keyed by match id ("Match Id"); the history has the result and score.
  const byMatch = new Map();
  for (const item of stats?.items ?? []) {
    const s = item.stats ?? {};
    const id = s["Match Id"] ?? s.match_id;
    if (id) byMatch.set(id, s);
  }
  const matches = (history?.items ?? []).map((h) => {
    const s = byMatch.get(h.match_id) ?? {};
    const myFaction = Object.entries(h.teams ?? {}).find(([, t]) => (t.players ?? []).some((p) => p.player_id === player.player_id))?.[0];
    const winner = h.results?.winner;
    const scores = h.results?.score ?? {};
    const mine = myFaction ? scores[myFaction] : null;
    const theirs = myFaction ? Object.entries(scores).find(([k]) => k !== myFaction)?.[1] : null;
    const result = s.Result ?? s.result;
    return {
      id: h.match_id,
      finishedAt: h.finished_at ? h.finished_at * 1000 : null,
      kind: "faceit",
      map: mapName(s.Map ?? s.map),
      outcome: result != null ? (String(result) === "1" ? "win" : "loss") : winner && myFaction ? (winner === myFaction ? "win" : "loss") : null,
      // The history's score is maps won (1-0 for one map); the stats have the rounds ("13 / 9").
      score: parseScore(s.Score ?? s.score, mine, theirs, num(s["Final Score"])),
      kills: num(s.Kills ?? s.kills),
      deaths: num(s.Deaths ?? s.deaths),
      assists: num(s.Assists ?? s.assists),
      adr: num(s.ADR ?? s.adr),
    };
  });
  return {
    source: "faceit",
    id: player.player_id,
    steam64: player.steam_id_64 ?? cs2.game_player_id ?? null,
    name: player.nickname,
    avatar: player.avatar || null,
    country: player.country ?? null,
    url: String(player.faceit_url ?? `https://www.faceit.com/en/players/${player.nickname}`).replace("{lang}", "en"),
    faceitElo: cs2.faceit_elo ?? null,
    faceitLevel: cs2.skill_level ?? null,
    region: cs2.region ?? null,
    matches,
  };
}

/** "13 / 16" (team order) -> [ours, theirs], using the player's own "Final Score". */
export function parseScore(text, mine, theirs, finalScore) {
  const parts = String(text ?? "").split(/\s*[/:-]\s*/).map(Number).filter(Number.isFinite);
  if (parts.length === 2) {
    if (finalScore != null && parts.includes(finalScore)) {
      const other = parts[0] === finalScore ? parts[1] : parts[0];
      return [finalScore, other];
    }
    return parts;
  }
  return mine != null && theirs != null ? [mine, theirs] : null;
}

/** One FACEIT match as a scoreboard (shaped like match_detail.dart's). */
export async function fetchFaceitMatch(env, id) {
  const body = await getJson(`${FACEIT}/matches/${encodeURIComponent(id)}/stats`, faceitHeaders(env), "FACEIT");
  const round = body.rounds?.[0] ?? {};
  const rs = round.round_stats ?? {};
  const teams = (round.teams ?? []).map((t) => ({
    // "team_notineki" (the captain's name) -> "Team notineki".
    id: String(t.team_stats?.Team ?? t.team_id).replace(/^team_/, "Team "),
    teamId: t.team_id,
    won: String(t.team_stats?.["Team Win"] ?? "") === "1" ? true : String(t.team_stats?.["Team Win"] ?? "") === "0" ? false : null,
    roundsWon: num(t.team_stats?.["Final Score"]),
    players: t.players ?? [],
  }));
  return {
    source: "faceit",
    id,
    map: mapName(rs.Map),
    mode: "faceit",
    startedAt: null,
    teams: teams.map((t, i) => ({ id: t.id, won: t.won, roundsWon: t.roundsWon, roundsLost: teams[1 - i]?.roundsWon ?? null })),
    players: teams.flatMap((t) =>
      t.players.map((p) => ({
        id: p.player_id,
        name: p.nickname,
        team: t.id,
        kills: num(p.player_stats?.Kills) ?? 0,
        deaths: num(p.player_stats?.Deaths) ?? 0,
        assists: num(p.player_stats?.Assists) ?? 0,
        stat: num(p.player_stats?.ADR) == null ? null : Math.round(num(p.player_stats.ADR)),
      })),
    ).sort((a, b) => b.kills - a.kills),
    statLabel: "ADR",
  };
}
