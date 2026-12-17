import {test} from "node:test";
import assert from "node:assert/strict";
import {withStaffOnExistingRelay,host} from "./same-worker.mjs";
const url="https://"+host;
const make = () => {
  const calls = [];
  const relay={
    async fetch(...args){calls.push(["relay",...args]);return new Response("existing");},
    async scheduled(...args){calls.push(["relay.cron",...args]);}
  };
  const staff={
    async fetch(req,env){calls.push(["staff",req,env]);await env.STAFF_LIMIT.limit({key:"fixture"});return new Response("staff");},
    async scheduled(...args){calls.push(["staff.cron",...args]);}
  };
  const env={DB:{},EDGE_LIMIT:{async limit(arg){calls.push(["limit",arg]);return {success:true};}},SLACK_BOT_TOKEN:"synthetic"};
  return {calls,env,worker:withStaffOnExistingRelay(relay,staff)};
};
const enabled = env => ({...env,LAM_STAFF_ENABLED:"1",LAM_STAFF_OWNER_EMAIL:"sample@example.org"});
test("existing enrollment, reports, and attestation remain untouched",async()=>{
  for (const suffix of ["/v1/enroll","/v1/reports","/v1/attest/challenge","/v1/attest/enroll"]) {
    const {calls,env,worker}=make(); const request=new Request(url+suffix); const e=enabled(env),ctx={};
    assert.equal(await (await worker.fetch(request,e,ctx)).text(),"existing");
    assert.deepEqual(calls,[["relay",request,e,ctx]]);
  }
});
test("Staff is closed by default and rejects a different host",async()=>{
  const {calls,env,worker}=make();
  assert.equal((await worker.fetch(new Request(url+"/v1/staff/sign-in"),env)).status,404);
  assert.equal((await worker.fetch(new Request("https://fixture.invalid/v1/staff/sign-in"),enabled(env))).status,404);
  assert.deepEqual(calls,[]);
});
test("Staff shares the database but not Slack binding or rate-limit keys",async()=>{
  const {calls,env,worker}=make();
  assert.equal(await (await worker.fetch(new Request(url+"/v1/staff/sign-in"),enabled(env))).text(),"staff");
  assert.equal(calls[0][2].DB,env.DB);
  // Staff now receives the Slack token only to delete a report's own message on the supervisor's request.
  assert.equal(calls[0][2].SLACK_BOT_TOKEN,"synthetic");
  assert.equal(calls[0][2].LAM_STAFF_MODERATION_WIRED,undefined);
  assert.deepEqual(calls[1],["limit",{key:"lam-staff:fixture"}]);
});
test("existing scheduled cleanup is preserved with optional Staff cleanup",async()=>{
  const {calls,env,worker}=make();
  const event={},ctx={}; await worker.scheduled(event,env,ctx);
  assert.deepEqual(calls,[["relay.cron",event,env,ctx]]);
  calls.length=0; const e=enabled(env); await worker.scheduled(event,e,ctx);
  assert.deepEqual(calls[0],["relay.cron",event,e,ctx]);
  assert.equal(calls[1][0],"staff.cron");
});
