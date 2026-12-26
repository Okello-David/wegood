import { execSync } from "node:child_process";
import { createClient } from "@supabase/supabase-js";

// Test helpers that talk to the LOCAL Supabase started by `npx supabase start`.
// The keys come from `supabase status`, so nothing secret is stored here; the
// local keys are the public demo keys every Supabase CLI install shares.

type LocalEnv = { url: string; serviceKey: string; publishableKey: string };

let cached: LocalEnv | undefined;

export function localSupabase(): LocalEnv {
  if (cached) return cached;
  const out = execSync("npx supabase status -o env", { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
  const read = (name: string) => {
    const match = out.match(new RegExp(`^${name}="?([^"\\n]+)"?$`, "m"));
    if (!match) throw new Error(`supabase status has no ${name}. Is local Supabase running?`);
    return match[1];
  };
  cached = { url: read("API_URL"), serviceKey: read("SERVICE_ROLE_KEY"), publishableKey: read("ANON_KEY") };
  return cached;
}

function admin() {
  const { url, serviceKey } = localSupabase();
  return createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
}

// A one-time login token, the same thing the magic-link email carries.
// Visiting /auth/confirm?token_hash=… signs the browser in.
export async function magicTokenHash(email: string) {
  const { data, error } = await admin().auth.admin.generateLink({ type: "magiclink", email });
  if (error) throw error;
  return data.properties.hashed_token;
}

// A fresh user with their own room. A new email each run means old test data
// never gets in the way (local databases are throwaway anyway).
export async function seedUserWithRoom(roomName: string) {
  const email = `e2e-${Date.now()}-${Math.floor(Math.random() * 1e6)}@test.invalid`;
  const { url, publishableKey } = localSupabase();
  const { error: createError } = await admin().auth.admin.createUser({ email, email_confirm: true });
  if (createError) throw createError;

  // Sign in as that user (server-side, no browser) to create the room through
  // the same RPC the onboarding screen uses, so RLS and triggers all run.
  const user = createClient(url, publishableKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { error: otpError } = await user.auth.verifyOtp({ token_hash: await magicTokenHash(email), type: "magiclink" });
  if (otpError) throw otpError;
  const { error: roomError } = await user.rpc("create_room", { p_name: roomName });
  if (roomError) throw roomError;
  const { data: me } = await user.auth.getUser();
  await user.from("profiles").update({ display_name: "Tester", avatar_emoji: "🦊" }).eq("id", me.user!.id);
  return { email };
}
