import {createStaffWorker} from "./staff.mjs";
export const host = "lam-bug-relay.yoelcohen069.workers.dev";
const unavailable = () => Response.json({code:"unavailable"}, {
  status:404,headers:{"cache-control":"no-store","x-content-type-options":"nosniff"}
});
// The only new dispatch is for Staff. Do not modify the existing reporter handlers.
export function withStaffOnExistingRelay(relay, staff=createStaffWorker()) {
  function staffConfig(env) {
    if (env.LAM_STAFF_ENABLED !== "1" || !env.DB || !env.LAM_STAFF_OWNER_EMAIL) return null;
    const limiter = env.STAFF_LIMIT ?? env.EDGE_LIMIT;
    if (typeof limiter?.limit !== "function") return null;
    return {
      DB:env.DB,
      STAFF_LIMIT:{limit:({key})=>limiter.limit({key:"lam-staff:"+key})},
      LAM_STAFF_ENABLED:"1", LAM_STAFF_OWNER_EMAIL:env.LAM_STAFF_OWNER_EMAIL,
      LAM_STAFF_HOST:host,
      // Do not enable moderation before checking it against existing reporter ingress.
      LAM_STAFF_MODERATION_WIRED:"0"
    };
  }
  return {
    ...relay,
    async fetch(request,env,ctx) {
      const url = new URL(request.url);
      if (!url.pathname.startsWith("/v1/staff/")) return relay.fetch(request,env,ctx);
      const config = staffConfig(env);
      if (!config || url.protocol !== "https:" || url.host !== host) return unavailable();
      return staff.fetch(request,config);
    },
    async scheduled(event,env,ctx) {
      const current = await relay.scheduled?.(event,env,ctx);
      const config = staffConfig(env);
      if (config) await staff.scheduled(event,config);
      return current;
    }
  };
}
