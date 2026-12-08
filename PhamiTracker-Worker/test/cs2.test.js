import test from "node:test";
import assert from "node:assert/strict";
import worker from "../src/index.js";
import { mapName, normalizeFaceitProfile, normalizeLeetifyProfile, resolveSteam } from "../src/cs2.js";

const ID = "76561198012345678";

function emptyDb(cached = []) {
  return {
    prepare: (sql) => {
      let args = [];
      const stmt = {
        bind: (...a) => ((args = a), stmt),
        first: async () => null,
        all: async () => ({ results: [] }),
        run: async () => (sql.startsWith("INSERT OR REPLACE INTO cache") && cached.push(args), {}),
      };
      return stmt;
    },
  };
}

const call = (path, env) =>
  worker.fetch(new Request(`https://t.test${path}`), env, { waitUntil: () => {} }).then(async (r) => ({ status: r.status, body: await r.json() }));

const leetifyProfile = {
  privacy_mode: "public",
  winrate: 0.54,
  total_matches: 812,
  name: "Phami",
  steam64_id: ID,
  id: "b1c2d3e4-0000-1111-2222-333344445555",
  ranks: { leetify: 2.31, premier: 15230, faceit: 7, faceit_elo: 1534, wingman: 12, renown: 3, competitive: [{ map_name: "de_mirage", rank: 15 }] },
  rating: { aim: 78.4, positioning: 61.2, utility: 55, clutch: 0.12, opening: 0.03, ct_leetify: 0.01, t_leetify: 0.02 },
  // As Leetify sends them: Premier is "matchmaking" with rank type 11 (12 Competitive, 7 Wingman).
  recent_matches: [
    { id: "m-3", finished_at: "2026-11-30T21:00:00Z", data_source: "matchmaking", outcome: "win", rank: 0, rank_type: 12, map_name: "de_cbble", score: [13, 3] },
    { id: "m-2", finished_at: "2026-11-30T20:10:00Z", data_source: "matchmaking", outcome: "win", rank: 15230, rank_type: 11, map_name: "de_ancient", score: [13, 9] },
    { id: "m-1", finished_at: "2026-11-30T19:20:00Z", data_source: "faceit", outcome: "loss", rank: 0, rank_type: null, map_name: "de_nuke", score: [10, 13] },
    { id: "m-0", finished_at: "2026-11-29T19:20:00Z", data_source: "hltv", outcome: "loss", rank: 0, rank_type: null, map_name: "de_nuke", score: [10, 13] },
  ],
};

test("Steam input: ID, profile links, custom URLs and Leetify links", async (t) => {
  assert.deepEqual(await resolveSteam(ID), { steam64: ID });
  assert.deepEqual(await resolveSteam(`https://steamcommunity.com/profiles/${ID}/`), { steam64: ID });
  assert.deepEqual(await resolveSteam(`https://leetify.com/app/profile/${ID}`), { steam64: ID });
  assert.deepEqual(await resolveSteam("https://leetify.com/app/profile/b1c2d3e4-0000-1111-2222-333344445555"), { leetifyId: "b1c2d3e4-0000-1111-2222-333344445555" });
  t.mock.method(globalThis, "fetch", async (url) => {
    assert.equal(String(url), "https://steamcommunity.com/id/ph4m1/?xml=1");
    return new Response(`<profile><steamID64>${ID}</steamID64></profile>`);
  });
  assert.deepEqual(await resolveSteam("https://steamcommunity.com/id/ph4m1"), { steam64: ID });
  await assert.rejects(resolveSteam(""), /Steam profile link/);
});

test("map names", () => {
  assert.equal(mapName("de_mirage"), "Mirage");
  assert.equal(mapName("cs_office"), "Office");
  assert.equal(mapName(null), null);
});

test("Premier profile (Leetify): CS Rating, Wingman and ratings; only Premier matches; nothing FACEIT", () => {
  const p = normalizeLeetifyProfile(leetifyProfile);
  assert.deepEqual([p.premier, p.wingman], [15230, 12]);
  assert.equal(p.ratings.aim, 78.4); // unchanged, per Leetify's guidelines
  assert.equal(p.url, `https://leetify.com/app/profile/${ID}`);
  // Competitive (12), FACEIT and HLTV matches are left out.
  assert.deepEqual(p.matches.map((m) => [m.id, m.kind, m.map, m.outcome, m.rank]), [["m-2", "premier", "Ancient", "win", 15230]]);
  for (const field of ["faceitLevel", "faceitElo", "competitive"]) assert.equal(field in p, false, field);
});

test("match types from Valve's rank types", async () => {
  const { kindOf } = await import("../src/cs2.js");
  assert.equal(kindOf(11, "matchmaking"), "premier");
  assert.equal(kindOf(12, "matchmaking"), "competitive");
  assert.equal(kindOf(7, "matchmaking"), "wingman");
  assert.equal(kindOf(null, "faceit"), "faceit");
  assert.equal(kindOf(null, "hltv"), "hltv");
});

test("Leetify route: resolves the input, cached briefly, friendly errors", async (t) => {
  const asked = [];
  t.mock.method(globalThis, "fetch", async (url, init) => {
    asked.push(String(url));
    assert.equal(init.headers._leetify_key, "lk");
    return String(url).includes("nobody") || String(url).includes("76561190000000000")
      ? Response.json({ message: "not found" }, { status: 404 })
      : Response.json(leetifyProfile);
  });
  const cached = [];
  const ok = await call(`/v1/cs2/leetify?q=${encodeURIComponent(`https://steamcommunity.com/profiles/${ID}`)}`, { DB: emptyDb(cached), LEETIFY_API_KEY: "lk" });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.premier, 15230);
  assert.equal(asked[0], `https://api-public.cs-prod.leetify.com/v3/profile?steam64_id=${ID}`);
  assert.equal(cached[0][0], `cs2:leetify:${ID}`);
  assert.ok(cached[0][2] - Date.now() <= 8 * 3_600_000); // never longer than Leetify allows

  const missing = await call("/v1/cs2/leetify?q=76561190000000000", { DB: emptyDb(), LEETIFY_API_KEY: "lk" });
  assert.deepEqual([missing.status, missing.body.error], [404, "Leetify has no data for that player."]);
  const bad = await call("/v1/cs2/leetify?q=", { DB: emptyDb() });
  assert.equal(bad.status, 400);
});

test("FACEIT profile: Elo, level, and recent matches with map, result and K/D/A", () => {
  const player = {
    player_id: "pid-1",
    nickname: "PH4M1",
    avatar: "https://a/av.png",
    country: "dk",
    steam_id_64: ID,
    faceit_url: "https://www.faceit.com/{lang}/players/PH4M1",
    games: { cs2: { faceit_elo: 1534, skill_level: 7, region: "EU", game_player_id: ID } },
  };
  const history = {
    items: [{
      match_id: "1-abc",
      finished_at: 1796000000,
      results: { winner: "faction1", score: { faction1: 1, faction2: 0 } },
      teams: { faction1: { players: [{ player_id: "pid-1" }] }, faction2: { players: [{ player_id: "x" }] } },
    }],
  };
  // "Score" is in team order; "Final Score" is the player's side.
  const stats = { items: [{ stats: { "Match Id": "1-abc", Map: "de_inferno", Result: "1", Score: "7 / 13", "Final Score": "13", Kills: "24", Deaths: "15", Assists: "4", ADR: "96.4" } }] };
  const p = normalizeFaceitProfile(player, history, stats);
  assert.deepEqual([p.name, p.faceitElo, p.faceitLevel, p.region], ["PH4M1", 1534, 7, "EU"]);
  assert.equal(p.url, "https://www.faceit.com/en/players/PH4M1");
  assert.deepEqual(p.matches[0], {
    id: "1-abc", finishedAt: 1796000000000, kind: "faceit", map: "Inferno", outcome: "win", score: [13, 7], kills: 24, deaths: 15, assists: 4, adr: 96.4,
  });
});

test("FACEIT route needs the key, and says so", async () => {
  const res = await call("/v1/cs2/faceit?q=PH4M1", { DB: emptyDb() });
  assert.equal(res.status, 502);
});

test("Premier profile with only pro matches: no matches listed", () => {
  const p = normalizeLeetifyProfile({
    ...leetifyProfile,
    recent_matches: [{ id: "h", finished_at: "2026-11-25T13:10:14Z", data_source: "hltv", outcome: "loss", rank: 0, rank_type: null, map_name: "de_nuke", score: [10, 13] }],
  });
  assert.deepEqual(p.matches, []);
});

test("FACEIT: the player's score first, whatever the team order", async () => {
  const { parseScore } = await import("../src/cs2.js");
  assert.deepEqual(parseScore("13 / 16", null, null, 16), [16, 13]);
  assert.deepEqual(parseScore("13 / 5", null, null, 13), [13, 5]);
  assert.deepEqual(parseScore("13 / 5", null, null, null), [13, 5]);
});

test("FACEIT: a nickname in the wrong case is found through search", async (t) => {
  const asked = [];
  t.mock.method(globalThis, "fetch", async (url) => {
    const u = new URL(url);
    asked.push(u.pathname);
    if (u.pathname === "/data/v4/players" && u.searchParams.get("nickname") === "DONK666") return Response.json({ message: "not found" }, { status: 404 });
    if (u.pathname === "/data/v4/search/players") return Response.json({ items: [{ nickname: "donk666", player_id: "pid-d" }, { nickname: "donk666x", player_id: "x" }] });
    if (u.pathname === "/data/v4/players/pid-d") return Response.json({ player_id: "pid-d", nickname: "donk666", games: { cs2: { faceit_elo: 5299, skill_level: 10 } } });
    return Response.json({ items: [] });
  });
  const res = await call("/v1/cs2/faceit?q=DONK666", { DB: emptyDb(), FACEIT_API_KEY: "fk" });
  assert.equal(res.status, 200);
  assert.deepEqual([res.body.name, res.body.faceitElo], ["donk666", 5299]);
  assert.ok(asked.includes("/data/v4/search/players"));
});

test("one CS2 player: a Steam link finds Premier and FACEIT, a nickname finds both too", async (t) => {
  const asked = [];
  const faceitPlayer = { player_id: "pid-p", nickname: "PH4M1", steam_id_64: ID, games: { cs2: { faceit_elo: 2110, skill_level: 10, game_player_id: ID } } };
  t.mock.method(globalThis, "fetch", async (url) => {
    const u = new URL(url);
    asked.push(`${u.host}${u.pathname}?${u.searchParams}`);
    if (u.host.includes("leetify")) return Response.json(leetifyProfile);
    if (u.pathname === "/data/v4/players" && u.searchParams.get("game_player_id") === ID) return Response.json(faceitPlayer);
    if (u.pathname === "/data/v4/players" && u.searchParams.get("nickname") === "PH4M1") return Response.json(faceitPlayer);
    if (u.pathname === "/data/v4/players") return Response.json({ message: "not found" }, { status: 404 });
    return Response.json({ items: [] });
  });
  const env = { DB: emptyDb(), LEETIFY_API_KEY: "lk", FACEIT_API_KEY: "fk" };

  const bySteam = await call(`/v1/cs2/player?q=${encodeURIComponent(`https://steamcommunity.com/profiles/${ID}`)}`, env);
  assert.equal(bySteam.status, 200);
  assert.equal(bySteam.body.premier.premier, 15230);
  assert.deepEqual([bySteam.body.faceit.name, bySteam.body.faceit.faceitElo], ["PH4M1", 2110]);
  assert.ok(asked.some((a) => a.includes(`game_player_id=${ID}`)));

  const byNick = await call("/v1/cs2/player?q=PH4M1", { ...env, DB: emptyDb() });
  assert.equal(byNick.status, 200);
  assert.equal(byNick.body.faceit.faceitLevel, 10);
  assert.equal(byNick.body.premier.premier, 15230); // through the Steam account FACEIT has
});

test("one CS2 player: only one side, or neither", async (t) => {
  t.mock.method(globalThis, "fetch", async (url) => {
    const u = new URL(url);
    if (u.host.includes("leetify")) return Response.json({ message: "not found" }, { status: 404 });
    if (u.host.includes("steamcommunity")) return new Response("<profile><error>The specified profile could not be found.</error></profile>");
    if (u.pathname === "/data/v4/players" && u.searchParams.get("nickname") === "solo") {
      return Response.json({ player_id: "pid-s", nickname: "solo", games: { cs2: { faceit_elo: 900, skill_level: 3 } } });
    }
    if (u.pathname.startsWith("/data/v4/players") && !u.pathname.includes("pid-s")) return Response.json({ message: "not found" }, { status: 404 });
    return Response.json({ items: [] });
  });
  const env = { DB: emptyDb(), LEETIFY_API_KEY: "lk", FACEIT_API_KEY: "fk" };
  // FACEIT only (no Steam account on FACEIT, so no Leetify): still a player.
  const faceitOnly = await call("/v1/cs2/player?q=solo", env);
  assert.equal(faceitOnly.status, 200);
  assert.equal(faceitOnly.body.premier, null);
  assert.equal(faceitOnly.body.faceit.faceitLevel, 3);
  // Nowhere: a friendly 404.
  const nobody = await call("/v1/cs2/player?q=nobodyatall", { ...env, DB: emptyDb() });
  assert.equal(nobody.status, 404);
  assert.match(nobody.body.error, /Leetify or FACEIT/);
  const empty = await call("/v1/cs2/player?q=", { ...env, DB: emptyDb() });
  assert.equal(empty.status, 400);
});
