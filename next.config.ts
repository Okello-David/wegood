import type { NextConfig } from "next";

// Phase 6: security headers, sent with every page and file.
//
// Content-Security-Policy (CSP) is a list of where the browser may load things
// from. If an attacker ever got HTML into the page, the browser would still
// refuse to send data to, or load scripts from, any other site.
//
// 'unsafe-inline' for scripts: Next.js puts small startup scripts inline in
// the HTML. The stricter option (a random "nonce" per request) would force
// every page to be rendered on each request and is more moving parts than this
// app needs. Trade-off written up in docs/security.md.
const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL ?? "";
// Realtime uses a websocket on the same host: https -> wss, http -> ws.
const supabaseWs = supabaseUrl.replace(/^http/, "ws");
const isDev = process.env.NODE_ENV === "development";

const csp = [
  "default-src 'self'",
  // React's dev mode evaluates code from strings; production never does.
  `script-src 'self' 'unsafe-inline'${isDev ? " 'unsafe-eval'" : ""}`,
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob:",
  "font-src 'self'",
  `connect-src 'self' ${supabaseUrl} ${supabaseWs}`.trim(),
  "worker-src 'self'",
  "manifest-src 'self'",
  "object-src 'none'",
  "base-uri 'self'",
  "form-action 'self'",
  // Nobody may show WeGood? inside a frame (stops "clickjacking").
  "frame-ancestors 'none'",
].join("; ");

const securityHeaders = [
  { key: "Content-Security-Policy", value: csp },
  // The older way of saying frame-ancestors 'none', for older browsers.
  { key: "X-Frame-Options", value: "DENY" },
  // Other sites see only "wegood.app", never the page path.
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  // Don't let the browser guess a file's type (e.g. run a .txt as a script).
  { key: "X-Content-Type-Options", value: "nosniff" },
  // Location only for our own pages (auto-home); camera and mic for nobody.
  { key: "Permissions-Policy", value: "geolocation=(self), camera=(), microphone=()" },
  // HSTS (always https) is added by Vercel on its domains.
];

// Cache Components is left off on purpose: almost every WeGood? page shows
// per-user, live data, so we keep Next's simpler default rendering model.
const nextConfig: NextConfig = {
  // Lets a phone on the same Wi-Fi use the dev server. Update it if your
  // computer's local IP changes.
  allowedDevOrigins: ["192.168.1.168"],
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
  async headers() {
    return [{ source: "/:path*", headers: securityHeaders }];
  },
};

export default nextConfig;
