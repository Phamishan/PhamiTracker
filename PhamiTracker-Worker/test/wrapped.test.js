import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { DatabaseSync } from "node:sqlite";
import { notifyWrapped, wrappedSendAt, WRAPPED_SPACING_MS, WRAPPED_WINDOW_MS } from "../src/wrapped.js";
import { registerDevice } from "../src/notify.js";

const HOUR = 3_600_000;
const DAY = 24 * HOUR;

function d1() {
  const db = new DatabaseSync(":memory:");
  db.exec("PRAGMA foreign_keys = ON"); // like D1
  for (const file of readdirSync(new URL("../migrations/", import.meta.url)).sort()) {
    db.exec(readFileSync(new URL(`../migrations/${file}`, import.meta.url), "utf8"));
  }
  const prepare = (sql) => {
    let args = [];
    const stmt = {
      bind: (...a) => ((args = a), stmt),
      first: async () => db.prepare(sql).get(...args) ?? null,
      all: async () => ({ results: db.prepare(sql).all(...args) }),
      run: async () => db.prepare(sql).run(...args),
    };
    return stmt;
  };
  return { prepare, batch: async (stmts) => { for (const s of stmts) await s.run(); }, raw: db };
}

function mockApns(t, pushes, clock) {
  t.mock.method(globalThis, "fetch", async (url, init) => {
    if (!String(url).includes("push.apple.com")) return new Response("nope", { status: 503 });
    pushes.push({ at: clock.now, token: String(url).split("/").pop(), body: JSON.parse(init.body) });
    return new Response(null, { status: 200 });
  });
  t.mock.method(crypto.subtle, "importKey", async () => ({}));
  t.mock.method(crypto.subtle, "sign", async () => new Uint8Array(64).buffer);
}

test("each phone's games get their own day in the last week, at a daytime hour", () => {
  const end = Date.UTC(2026, 11, 15, 18);
  for (const token of ["aa".repeat(32), "bb".repeat(32), "cc".repeat(32)]) {
    const times = ["apex", "valorant", "lol"].map((g) => wrappedSendAt(token, g, "S1", end));
    for (const at of times) {
      assert.ok(at >= end - WRAPPED_WINDOW_MS && at < end, "inside the last week");
      const hour = new Date(at).getUTCHours();
      assert.ok(hour >= 10 && hour < 20, `daytime, got ${hour}`);
    }
    const sorted = [...times].sort((a, b) => a - b);
    assert.ok(sorted[1] - sorted[0] >= WRAPPED_SPACING_MS && sorted[2] - sorted[1] >= WRAPPED_SPACING_MS, "on different days");
    assert.equal(wrappedSendAt(token, "apex", "S1", end), times[0], "the same every run");
  }
});

test("one Wrapped notification per game in the last week, spread out, only with 5+ games", async (t) => {
  const DB = d1();
  const apexEnd = Date.parse("2026-12-15T18:00:00Z");
  const lolEnd = Date.parse("2026-12-16T22:59:59Z");
  const env = {
    DB,
    APNS_KEY: "AAAA",
    APNS_KEY_ID: "wrapped-test",
    APNS_TEAM_ID: "t",
    APEX_SEASON: "Season 31 · Cipher",
    APEX_SPLIT: "1",
    APEX_SPLIT_START: "2026-11-03T18:00:00Z",
    APEX_SPLIT_END: "2026-12-15T18:00:00Z",
    LOL_SPLIT_NAME: "Season 2026",
    LOL_SPLIT_START: "2026-01-08T11:00:00Z",
    LOL_SPLIT_END: "2026-12-16T22:59:59Z",
  };
  // Cached season data, so the cron runs don't scrape: an act that doesn't end this month.
  const later = Date.parse("2027-06-01T00:00:00Z");
  DB.raw.prepare("INSERT INTO cache (key, value, expires_at) VALUES ('apex:season', ?, ?)").run(JSON.stringify({ season: "Season 31 · Cipher", split: null, splitStart: 0, splitEnd: later }), later);
  DB.raw.prepare("INSERT INTO cache (key, value, expires_at) VALUES ('valorant:acts', ?, ?)").run(JSON.stringify([{ name: "V26 · Act VI", start: 0, end: later }]), later);
  const clock = { now: 0 };
  const pushes = [];
  mockApns(t, pushes, clock);
  const addPlayer = (id, game, games) => {
    DB.raw.prepare("INSERT INTO players (id, game, name, platform, last_opened_at, created_at) VALUES (?, ?, ?, 'PC', 0, 0)").run(id, game, id);
    for (let i = 0; i < games; i++) {
      DB.raw.prepare("INSERT INTO matches (player_id, ts, delta, score_after, kind) VALUES (?, ?, 20, 1000, 'match')").run(id, Date.parse("2026-12-01T12:00:00Z") + i * HOUR);
    }
  };
  addPlayer("apex-1", "apex", 12);
  addPlayer("lol-1", "lol", 8);
  addPlayer("val-1", "valorant", 2); // too few games for a Wrapped
  const token = "ab".repeat(32);
  const register = () =>
    registerDevice(env, {
      token,
      sandbox: false,
      players: [],
      accounts: [{ game: "apex", playerId: "apex-1" }, { game: "lol", playerId: "lol-1" }, { game: "valorant", playerId: "val-1" }],
    }, clock.now);
  // Two days before the week: nothing yet.
  clock.now = apexEnd - 9 * DAY;
  await register();
  assert.equal(await notifyWrapped(env, clock.now), 0);

  // Every 15 minutes through both last weeks, re-registering (an app launch) now and then.
  for (clock.now = apexEnd - 8 * DAY; clock.now < lolEnd + DAY; clock.now += 15 * 60_000) {
    if (clock.now % (6 * HOUR) === 0) await register();
    await notifyWrapped(env, clock.now);
  }
  const wrapped = pushes.filter((p) => p.body.open === "wrapped");
  assert.deepEqual(wrapped.map((p) => p.body.game).sort(), ["apex", "lol"], "once each, not VALORANT (2 games)");
  assert.ok(Math.abs(wrapped[0].at - wrapped[1].at) >= WRAPPED_SPACING_MS, "not at the same time");
  const apex = wrapped.find((p) => p.body.game === "apex");
  assert.ok(apex.at >= apexEnd - WRAPPED_WINDOW_MS && apex.at < apexEnd, "in Apex's last week");
  assert.match(apex.body.aps.alert.title, /WRAPPED IS READY/);
  assert.match(apex.body.aps.alert.body, /Apex Season 31 · Cipher · Split 1 Wrapped is ready: 12 games/);
});
