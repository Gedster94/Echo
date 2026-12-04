// Echo: server-side score check.
// The game sends every finished run here. Only this function can write to
// best_scores and daily_scores (players have no write access to those tables).
import { createClient } from "npm:@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

const MODES = ["classic", "blackout", "daily"];
const MIN_MS_PER_ECHO = 500;   // an orb is always 180+ units away at 330 units/s, so < 0.5 s per echo is impossible
const RATE_PER_MIN = 10;       // finished runs per player per minute
const MAX_RUN_MS = 60 * 60 * 1000;
const DAY_MS = 86_400_000;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const token = (req.headers.get("Authorization") ?? "").replace(/^Bearer\s+/i, "");
  if (!token) return json({ error: "not_signed_in" }, 401);

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userErr } = await admin.auth.getUser(token);
  const user = userData?.user;
  if (userErr || !user) return json({ error: "not_signed_in" }, 401);
  const uid = user.id;

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "bad_input" }, 400); }
  const mode = String(body?.mode ?? "");
  const score = Number(body?.score);
  const dur = Number(body?.duration_ms);
  if (!MODES.includes(mode) || !Number.isInteger(score) || score < 0 || score > 9999 ||
      !Number.isFinite(dur) || dur < 0 || dur > MAX_RUN_MS) {
    return json({ error: "bad_input" }, 400);
  }

  // 1) rate limit: count + record this run in one locked database step
  const { data: logId, error: claimErr } = await admin.rpc("claim_submission", {
    p_user: uid, p_mode: mode, p_score: score, p_duration: Math.round(dur), p_limit: RATE_PER_MIN,
  });
  if (claimErr) return json({ error: "db_error" }, 500);
  if (logId == null) return json({ accepted: false, reason: "rate_limited" }, 429);
  // fills in the outcome on this run's log row
  const log = (accepted: boolean, reason: string | null) =>
    admin.from("score_submissions").update({ accepted, reason }).eq("id", logId);

  // 2) plausibility: every echo takes time to earn
  if (score > 0 && dur < score * MIN_MS_PER_ECHO) {
    await log(false, "too_fast");
    return json({ accepted: false, reason: "too_fast" });
  }

  // 3a) Daily Echo: one official score per player per day
  if (mode === "daily") {
    const day = String(body?.day ?? "");
    const dayMs = /^\d{4}-\d{2}-\d{2}$/.test(day) ? Date.parse(day + "T00:00:00Z") : NaN;
    const todayMs = Date.parse(new Date().toISOString().slice(0, 10) + "T00:00:00Z");
    if (Number.isNaN(dayMs) || Math.abs(dayMs - todayMs) > DAY_MS) {   // ±1 day for time zones
      await log(false, "wrong_day");
      return json({ accepted: false, reason: "wrong_day" });
    }
    const { error: insErr } = await admin.from("daily_scores").insert({ user_id: uid, day, score });
    if (insErr) {
      if (insErr.code === "23505") { await log(false, "already_played"); return json({ accepted: false, reason: "already_played" }); }
      await log(false, "db_error");
      return json({ error: "db_error" }, 500);
    }
    await log(true, null);
    const { count: above } = await admin.from("daily_scores")
      .select("user_id", { count: "exact", head: true }).eq("day", day).gt("score", score);
    return json({ accepted: true, improved: true, best: score, rank: (above ?? 0) + 1 });
  }

  // 3b) Classic / Blackout: keep each player's best (atomic in the database)
  const { data: rb, error: rbErr } = await admin.rpc("record_best", { p_user: uid, p_mode: mode, p_score: score });
  if (rbErr || !rb?.length) { await log(false, "db_error"); return json({ error: "db_error" }, 500); }
  const best: number = rb[0].best;
  const improved: boolean = rb[0].improved;
  await log(true, improved ? null : "not_a_best");
  const { count: above } = await admin.from("best_scores")
    .select("user_id", { count: "exact", head: true }).eq("mode", mode).gt("score", best);
  return json({ accepted: true, improved, best, rank: (above ?? 0) + 1 });
});
