// Phase 6: the `jobs` Edge Function and the pg_cron <-> AWS switch.
//
// Proves: the endpoint refuses a missing or wrong secret and unknown jobs;
// it does nothing while pg_cron is in charge; after set_scheduler('aws') the
// pg_cron jobs are gone and every job runs through the endpoint; switching
// back restores all four cron jobs. Also that app users (anon, signed in)
// can't call the job runner or the switch.
//
// Needs local Supabase with the edge runtime and JOBS_SECRET in
// supabase/functions/.env. Always switches back to pg_cron at the end.
//
// Run: node supabase/tests/jobs_endpoint.mjs

import { execFileSync } from "node:child_process";
import { randomBytes } from "node:crypto";
import { readFileSync } from "node:fs";
import { createClient } from "@supabase/supabase-js";

function readEnv(path) {
  return Object.fromEntries(
    readFileSync(path, "utf8")
      .split("\n")
      .filter((line) => line.includes("=") && !line.startsWith("#"))
      .map((line) => [line.slice(0, line.indexOf("=")), line.slice(line.indexOf("=") + 1).trim()]),
  );
}

const app = readEnv(".env.local");
const fn = readEnv("supabase/functions/.env");
const URL_ = "http://127.0.0.1:54321";
const JOBS = `${URL_}/functions/v1/jobs`;
const options = { auth: { persistSession: false, autoRefreshToken: false } };

function psql(sql) {
  return execFileSync(
    "docker",
    ["exec", "-i", "supabase_db_wegood", "psql", "-U", "postgres", "-At", "-v", "ON_ERROR_STOP=1", "-c", sql],
    { encoding: "utf8" },
  ).trim();
}

let failures = 0;
function check(name, ok, detail = "") {
  if (!ok) failures += 1;
  console.log(`${ok ? "PASS" : "FAIL"}  ${name}${ok || !detail ? "" : `\n      ${detail}`}`);
}

async function call(job, secret) {
  const headers = secret === undefined ? {} : { "x-jobs-secret": secret };
  const res = await fetch(`${JOBS}/${job}`, { method: "POST", headers });
  let body = null;
  try {
    body = await res.json();
  } catch {
    // not JSON
  }
  return { status: res.status, body };
}

const cronCount = () =>
  Number(psql(`select count(*) from cron.job where jobname like 'wegood-%' and jobname in
    ('wegood-escalate-urgent','wegood-clear-expired-statuses','wegood-auto-messages','wegood-weekly-mvp')`));

const ALL = ["escalate_requests", "expire_statuses", "auto_messages", "weekly_mvp"];
const secret = fn.JOBS_SECRET;

try {
  console.log("-- Who may call --");
  let r = await call("expire_statuses");
  check("no secret -> 401", r.status === 401, JSON.stringify(r.body));
  r = await call("expire_statuses", "x".repeat(secret.length));
  check("wrong secret (same length) -> 401", r.status === 401, JSON.stringify(r.body));
  r = await call("drop_everything", secret);
  check("unknown job -> 404", r.status === 404, JSON.stringify(r.body));
  const get = await fetch(`${JOBS}/expire_statuses`, { headers: { "x-jobs-secret": secret } });
  check("GET -> 405", get.status === 405);

  // App users must not reach the runner or the switch, even with a session.
  const anon = createClient(URL_, app.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, options);
  const anonCall = await anon.rpc("run_scheduled_job", { p_job: "expire_statuses" });
  check("anon can't call run_scheduled_job", anonCall.error !== null, JSON.stringify(anonCall));
  const admin = createClient(URL_, app.SUPABASE_SERVICE_ROLE_KEY, options);
  const email = `jobs-${randomBytes(4).toString("hex")}@test.invalid`;
  const password = randomBytes(12).toString("hex");
  const created = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  const user = createClient(URL_, app.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, options);
  await user.auth.signInWithPassword({ email, password });
  const userCall = await user.rpc("run_scheduled_job", { p_job: "expire_statuses" });
  check("signed-in user can't call run_scheduled_job", userCall.error !== null, JSON.stringify(userCall));
  await admin.auth.admin.deleteUser(created.data.user.id);
  check(
    "nobody but the owner may run set_scheduler",
    psql(`select bool_or(has_function_privilege(r, 'private.set_scheduler(text)', 'execute'))
          from unnest(array['anon','authenticated','service_role']) r`) === "f",
  );

  console.log("\n-- pg_cron in charge (the default) --");
  psql("select private.set_scheduler('pg_cron')");
  check("4 pg_cron jobs exist", cronCount() === 4, `found ${cronCount()}`);
  r = await call("expire_statuses", secret);
  check("endpoint answers but skips", r.status === 200 && r.body.skipped === true, JSON.stringify(r.body));

  console.log("\n-- Switched to AWS --");
  psql("select private.set_scheduler('aws')");
  check("pg_cron jobs removed", cronCount() === 0, `found ${cronCount()}`);
  for (const job of ALL) {
    r = await call(job, secret);
    check(
      `${job} runs`,
      r.status === 200 && r.body.skipped === false && Number.isInteger(r.body.result),
      JSON.stringify(r.body),
    );
  }
  // A status whose "bringing" expired gets cleared by expire_statuses.
  const someone = psql("select user_id from public.statuses limit 1");
  if (someone) {
    psql(`alter table public.statuses disable trigger statuses_touch;
          update public.statuses set bringing = 'food', expires_at = now() - interval '1 minute' where user_id = '${someone}';
          alter table public.statuses enable trigger statuses_touch;`);
    r = await call("expire_statuses", secret);
    const left = psql(`select coalesce(bringing, '<cleared>') from public.statuses where user_id = '${someone}'`);
    check("expire_statuses really clears an expired status", r.body.result >= 1 && left === "<cleared>", `${JSON.stringify(r.body)} ${left}`);
  }
  psql("select private.set_scheduler('aws')");
  check("switching to aws twice is harmless", cronCount() === 0);
} finally {
  console.log("\n-- Back to pg_cron --");
  psql("select private.set_scheduler('pg_cron')");
  check("all 4 pg_cron jobs restored", cronCount() === 4, `found ${cronCount()}`);
  check("flag says pg_cron", psql("select value from private.settings where key = 'scheduler'") === "pg_cron");
}

console.log(failures === 0 ? "\nALL JOBS ENDPOINT CHECKS PASSED" : `\n${failures} CHECK(S) FAILED`);
process.exit(failures === 0 ? 0 : 1);
