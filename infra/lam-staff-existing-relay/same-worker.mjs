import {createStaffWorker} from "./staff.mjs";
export const host = "lam-bug-relay.yoelcohen069.workers.dev";
export const weeklyReports = 10, blockSeconds = 86400, weekSeconds = 7 * 86400;
const unavailable = () => Response.json({code:"unavailable"}, {
  status:404,headers:{"cache-control":"no-store","x-content-type-options":"nosniff"}
});
const limited = seconds => Response.json({status:"report_limit"}, {
  status:429,headers:{"cache-control":"no-store, private","content-security-policy":"default-src 'none'",
    "x-content-type-options":"nosniff","retry-after":String(Math.max(1, Math.min(blockSeconds, seconds)))}
});
// Opens the app on the invitation; the page never checks or reveals whether the code is valid.
function invitePage(code) {
  const target = "localagentllm://staff-invite/" + code;
  const html = `<!doctype html><html lang="fr"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>Invitation Local Agent LAM</title>
<style>body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#000;color:#fff;font:17px -apple-system,system-ui,sans-serif;text-align:center}
main{max-width:340px;padding:24px}h1{font-size:24px}p{color:#d1d1d6;line-height:1.45}a{display:block;margin-top:24px;background:#0a84ff;color:#fff;text-decoration:none;font-weight:600;border-radius:14px;padding:15px}</style></head>
<body><main><h1>Invitation administrateur</h1><p>Ouvre Local Agent LAM sur ton iPhone, puis connecte-toi avec Apple pour accepter. L’invitation est valable 24 h et ne sert qu’une fois.</p>
<a href="${target}">Ouvrir Local Agent LAM</a></main></body></html>`;
  return new Response(html, {headers:{"content-type":"text/html; charset=utf-8","cache-control":"no-store, private",
    "content-security-policy":"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    "x-content-type-options":"nosniff","referrer-policy":"no-referrer","x-frame-options":"DENY"}});
}
// Weekly guard in front of the reporter: the supervisor's trusted installation is never limited;
// any other installation is held for 24 h once it has sent `weeklyReports` reports in 7 days.
export async function reportGuard(request, env, now = Math.floor(Date.now()/1000)) {
  const device = request.headers.get("x-lam-device") ?? "";
  const id = request.headers.get("idempotency-key") ?? "";
  if (!/^[a-f0-9]{32}$/.test(device) || !env.DB) return null;
  const db = env.DB;
  if (await db.prepare("SELECT 1 AS ok FROM staff_trusted_devices WHERE device=?").bind(device).first()) return null;
  if (id && await db.prepare("SELECT 1 AS ok FROM reports WHERE device=? AND id=?").bind(device, id).first()) return null;
  const hold = await db.prepare("SELECT until FROM report_limits WHERE device=?").bind(device).first();
  if (hold && hold.until > now) return limited(hold.until - now);
  const since = Math.max(now - weekSeconds, hold?.until ?? 0);
  const sent = await db.prepare("SELECT COUNT(*) AS n FROM reports WHERE device=? AND created_at>?").bind(device, since).first();
  if ((sent?.n ?? 0) < weeklyReports) return null;
  await db.prepare(`INSERT INTO report_limits(device,until) VALUES (?,?)
    ON CONFLICT(device) DO UPDATE SET until=excluded.until`).bind(device, now + blockSeconds).run();
  return limited(blockSeconds);
}
// Keeps what the reporter accepted (text, name, version, model, up to two PNG captures) for Staff, 14 days.
// Written only when the reporter stored the report, so nothing unverified is kept.
export async function keepReportContent(body, request, env, now = Math.floor(Date.now()/1000)) {
  const device = request.headers.get("x-lam-device") ?? "", id = request.headers.get("idempotency-key") ?? "";
  if (!/^[a-f0-9]{32}$/.test(device) || !/^[a-f0-9-]{36}$/.test(id) || !env.DB) return;
  const db = env.DB;
  if (!(await db.prepare("SELECT 1 AS ok FROM reports WHERE device=? AND id=? AND state IN ('sent','unconfirmed')").bind(device, id).first())) return;
  let data;
  try { data = JSON.parse(new TextDecoder("utf-8", {fatal:true}).decode(body)); } catch { return; }
  const text = (v, n) => typeof v === "string" ? v.trim().slice(0, n) : "";
  const shots = Array.isArray(data.screenshots) ? data.screenshots.filter(v => typeof v === "string" && v.length <= 262144 && /^[A-Za-z0-9+/=]+$/.test(v)).slice(0, 2) : [];
  await db.batch([
    db.prepare(`INSERT INTO report_contents(device,id,created_at,description,reporter,build,model) VALUES (?,?,?,?,?,?,?)
      ON CONFLICT(device,id) DO NOTHING`).bind(device, id, now, text(data.description, 1500), text(data.reporter_name, 80), text(data.build, 40), text(data.model, 50)),
    ...shots.map((png, idx) => db.prepare(`INSERT INTO report_captures(device,id,idx,created_at,png) VALUES (?,?,?,?,?)
      ON CONFLICT(device,id,idx) DO NOTHING`).bind(device, id, idx, now, png))
  ]);
}
// The only new dispatch is for Staff, invitations and the weekly guard; reporter handlers are unchanged.
export function withStaffOnExistingRelay(relay, staff=createStaffWorker()) {
  function staffConfig(env) {
    if (env.LAM_STAFF_ENABLED !== "1" || !env.DB) return null;
    const limiter = env.STAFF_LIMIT ?? env.EDGE_LIMIT;
    if (typeof limiter?.limit !== "function") return null;
    return {
      DB:env.DB,
      STAFF_LIMIT:{limit:({key})=>limiter.limit({key:"lam-staff:"+key})},
      LAM_STAFF_ENABLED:"1",
      LAM_STAFF_HOST:host,
      // Optional agent keys, added by the owner as Cloudflare secrets; absent means the agent is off.
      OPENAI_API_KEY:env.OPENAI_API_KEY, ANTHROPIC_API_KEY:env.ANTHROPIC_API_KEY,
      // Used only to delete a report's own Slack message or files when the supervisor asks.
      SLACK_BOT_TOKEN:env.SLACK_BOT_TOKEN, LAM_SLACK_CHANNEL:env.LAM_SLACK_CHANNEL,
      LAM_AGENT_OPENAI_MODEL:env.LAM_AGENT_OPENAI_MODEL, LAM_AGENT_CLAUDE_MODEL:env.LAM_AGENT_CLAUDE_MODEL
    };
  }
  return {
    ...relay,
    async fetch(request,env,ctx) {
      const url = new URL(request.url);
      if (url.protocol === "https:" && url.host === host && request.method === "GET" && !url.search) {
        const invite = url.pathname.match(/^\/i\/([0-9a-f]{64})$/);
        if (invite) return invitePage(invite[1]);
      }
      if (url.pathname.startsWith("/v1/staff/")) {
        const config = staffConfig(env);
        if (!config || url.protocol !== "https:" || url.host !== host) return unavailable();
        return staff.fetch(request,config);
      }
      if (url.pathname === "/v1/reports" && request.method === "POST" && url.host === host) {
        try {
          const held = await reportGuard(request, env);
          if (held) return held;
        } catch {
          return Response.json({status:"unconfirmed"},{status:503,headers:{"cache-control":"no-store, private"}});
        }
        const copy = request.clone();
        const response = await relay.fetch(request,env,ctx);
        if (response.status === 200 || response.status === 202) {
          try { await keepReportContent(new Uint8Array(await copy.arrayBuffer()), copy, env); } catch {}
        }
        return response;
      }
      return relay.fetch(request,env,ctx);
    },
    async scheduled(event,env,ctx) {
      const current = await relay.scheduled?.(event,env,ctx);
      const config = staffConfig(env);
      if (config) await staff.scheduled(event,config);
      return current;
    }
  };
}
