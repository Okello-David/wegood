// jobs: the door AWS uses to run WeGood?'s scheduled jobs.
//
//   POST /functions/v1/jobs/<job>     header  x-jobs-secret: <JOBS_SECRET>
//
// <job> is escalate_requests, expire_statuses, auto_messages or weekly_mvp.
//
// Why an Edge Function in between, instead of AWS calling the database API
// directly? The database call needs the service role key (it bypasses RLS).
// This way that key stays inside Supabase; AWS only holds JOBS_SECRET, which
// can do exactly one thing: press one of these four buttons.

import { createClient } from "npm:@supabase/supabase-js@2";

const JOBS = ["escalate_requests", "expire_statuses", "auto_messages", "weekly_mvp"];

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

// Same constant-time comparison as `notify`: === can leak, through timing,
// how many leading characters of a guess were right.
function sameSecret(a: string, b: string) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  const secret = Deno.env.get("JOBS_SECRET");
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  // Refuse to run at all if the secret was never set: an empty secret
  // must not mean "no secret needed".
  if (!secret || secret.length < 32 || !supabaseUrl || !serviceKey) {
    return json({ error: "not_configured" }, 500);
  }

  const given = req.headers.get("x-jobs-secret") ?? "";
  if (!sameSecret(given, secret)) return json({ error: "bad_secret" }, 401);

  // The last part of the path is the job name: /jobs/escalate_requests.
  const job = new URL(req.url).pathname.split("/").filter(Boolean).pop() ?? "";
  if (!JOBS.includes(job)) return json({ error: "unknown_job", job }, 404);

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const started = Date.now();
  const { data, error } = await admin.rpc("run_scheduled_job", { p_job: job });
  const ms = Date.now() - started;

  if (error) {
    console.error(JSON.stringify({ job, ms, error: error.message }));
    return json({ job, ms, error: error.message }, 500);
  }
  console.log(JSON.stringify({ job, ms, ...data }));
  return json({ ...data, ms });
});
