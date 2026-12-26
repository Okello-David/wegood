// WeGood? scheduled-job runner (AWS Lambda, Node.js).
//
// EventBridge Scheduler invokes this with an event like
//   { "job": "escalate_requests" }
// and it POSTs to the Supabase Edge Function `jobs/<job>` with the shared
// secret. That's all: the real work happens in the database.
//
// Configuration lives in SSM Parameter Store (not in environment variables,
// so the secret isn't visible in the Lambda console):
//   PARAM_URL    -> e.g. https://<project>.supabase.co/functions/v1/jobs
//   PARAM_SECRET -> the same value as JOBS_SECRET in Supabase (SecureString)
//
// Errors are THROWN on purpose: a thrown error counts in the Lambda "Errors"
// metric, which is what the CloudWatch alarm watches.

import { GetParametersCommand, SSMClient } from "@aws-sdk/client-ssm"; // built into the Node.js runtime

const JOBS = new Set(["escalate_requests", "expire_statuses", "auto_messages", "weekly_mvp"]);
const TIMEOUT_MS = 8000;

const ssm = new SSMClient({});

// Read once per "cold start" (when AWS creates a fresh copy of the function),
// then reused by every invocation that copy handles. Saves an SSM call per run.
let configPromise;

async function loadConfig() {
  const names = [process.env.PARAM_URL, process.env.PARAM_SECRET];
  const out = await ssm.send(new GetParametersCommand({ Names: names, WithDecryption: true }));
  if (out.InvalidParameters?.length) {
    throw new Error(`Missing SSM parameters: ${out.InvalidParameters.join(", ")}`);
  }
  const byName = Object.fromEntries(out.Parameters.map((p) => [p.Name, p.Value]));
  return { url: byName[process.env.PARAM_URL].replace(/\/+$/, ""), secret: byName[process.env.PARAM_SECRET] };
}

export async function handler(event) {
  const job = event?.job;

  // Lets you test the alarm on purpose:
  //   aws lambda invoke --function-name wegood-jobs --payload '{"job":"__fail__"}' ...
  if (job === "__fail__") throw new Error("Forced failure to test the CloudWatch alarm");
  if (!JOBS.has(job)) throw new Error(`Unknown job: ${JSON.stringify(job)}`);

  configPromise ??= loadConfig().catch((error) => {
    configPromise = undefined; // don't cache a failure; retry next time
    throw error;
  });
  const { url, secret } = await configPromise;

  const started = Date.now();
  const res = await fetch(`${url}/${job}`, {
    method: "POST",
    headers: { "x-jobs-secret": secret },
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  const text = await res.text();
  const ms = Date.now() - started;

  // One JSON line per run: easy to search in CloudWatch Logs Insights.
  const line = { job, status: res.status, ms, body: text.slice(0, 500) };
  if (!res.ok) {
    console.error(JSON.stringify(line));
    throw new Error(`jobs/${job} answered ${res.status}`);
  }
  console.log(JSON.stringify(line));
  return line;
}
