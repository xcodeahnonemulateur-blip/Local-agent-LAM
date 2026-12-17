import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { generateKeyPairSync, sign } from 'node:crypto';
import { createStaffWorker } from './staff.mjs';
import { reportGuard, keepReportContent } from './same-worker.mjs';

const read = p => readFileSync(new URL(p, import.meta.url), 'utf8');
const schema = read('./staff-schema.sql') + ';' + read('./staff-v2.sql');
const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const {privateKey:foreignKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const key={...publicKey.export({format:'jwk'}),kid:'fake-apple-key',use:'sig',alg:'RS256'};
const OWNER='000111.owner.subject.0001', OTHER='000222.other.subject.0002', THIRD='000333.third.subject.0003';

function setup() {
  const local=new DatabaseSync(':memory:');
  local.exec(schema+`; CREATE TABLE devices(id TEXT PRIMARY KEY, public_key TEXT, origin TEXT, expires_at INTEGER, revoked INTEGER DEFAULT 0);
     CREATE TABLE reports(device TEXT, id TEXT, day INTEGER, created_at INTEGER, state TEXT, PRIMARY KEY(device,id));
     INSERT INTO staff_owner(id,subject,approved_reference) VALUES (1,'${OWNER}','${'a'.repeat(32)}');`);
  const wrap=s=>({bind(...args){const st=local.prepare(s);return {
    async run(){return {meta:{changes:st.run(...args).changes}};},
    async first(){return st.get(...args) ?? null;},
    async all(){return {results:st.all(...args)};}
  };}});
  const DB={prepare:wrap,batch:async xs=>{const out=[];for(const x of xs) out.push(await x.run());return out;}};
  const host='lam-bug-relay.yoelcohen069.workers.dev';
  const env={DB,LAM_STAFF_ENABLED:'1',LAM_STAFF_HOST:host,STAFF_LIMIT:{limit:async()=>({success:true})}};
  const t={value:1797429600}, keys={outage:false}, agentCalls=[], slack={shares:{}, failFile:null};
  const worker=createStaffWorker({now:()=>t.value,fetchImpl:async(url,params)=>{
    if (url==='https://api.anthropic.com/v1/messages') {
      agentCalls.push(['claude',JSON.parse(params.body),params.headers]);
      return Response.json({stop_reason:'end_turn',content:[{type:'thinking',thinking:''},{type:'text',text:'Résumé Claude'}]});
    }
    if (url.startsWith('https://slack.com/api/')) {
      const endpoint=new URL(url), method=endpoint.pathname.split('/').pop();
      const body=params.method==='GET'?Object.fromEntries(endpoint.searchParams):JSON.parse(params.body);
      agentCalls.push(['slack',method,body]);
      if (method==='files.info') {
        assert.equal(params.method,'GET');
        return Response.json(slack.shares[body.file] ?
          {ok:true,file:{id:body.file,shares:slack.shares[body.file]}} : {ok:false,error:'missing_scope'});
      }
      if (method==='files.delete' && slack.failFile===body.file) return Response.json({ok:false,error:'internal_error'});
      return Response.json({ok:true});
    }
    if (url==='https://api.openai.com/v1/chat/completions') {
      agentCalls.push(['chatgpt',JSON.parse(params.body),params.headers]);
      return Response.json({choices:[{message:{content:'Résumé ChatGPT'}}]});
    }
    assert.equal(url,'https://appleid.apple.com/auth/keys');
    assert.equal(params.redirect,'manual');
    if (keys.outage) throw new TypeError('network');
    return Response.json({keys:[key]});
  }});
  const apple=(nonce,claims={},signer=privateKey)=>{
    const base=x=>Buffer.from(JSON.stringify(x)).toString('base64url');
    const m=base({alg:'RS256',kid:key.kid})+'.'+base({iss:'https://appleid.apple.com',aud:'com.localagentllm.apple',
      iat:t.value,exp:t.value+300,nonce,sub:OWNER,...claims});
    return m+'.'+sign('RSA-SHA256',Buffer.from(m),signer).toString('base64url');
  };
  async function post(route,body={},token='') {
    const headers={'content-type':'application/json','cf-connecting-ip':'127.0.0.1',...(token?{authorization:'Bearer '+token}:{})};
    const r=await worker.fetch(new Request('https://'+host+'/v1/staff/'+route,{method:'POST',headers,body:JSON.stringify(body)}),env);
    return {...await r.json(),status:r.status};
  }
  async function signIn(sub,extra={},claims={},signer) {
    const {nonce}=await post('challenge');
    return post('sign-in',{nonce,identity_token:apple(nonce,{sub,...claims},signer),...extra});
  }
  return {local,DB,env,t,keys,post,signIn,agentCalls,slack};
}

test('supervisor is recognised from the stored owner alone; the session renews each time Staff is opened', async()=>{
  const s=setup(), r=await s.signIn(OWNER);
  assert.equal(r.status,200);
  assert.equal(r.expires_at-s.t.value,30*86400);
  const me=await s.post('me',{},r.session);
  assert.deepEqual([me.role,me.name],['supervisor','Dave']);
  for (let i=0;i<12;i++) { s.t.value+=25*86400; assert.equal((await s.post('me',{},r.session)).status,200); }
  s.t.value+=31*86400;
  assert.equal((await s.post('me',{},r.session)).status,401);
});
test('nobody else gets in without an invitation, whatever their claims', async()=>{
  const s=setup();
  assert.equal((await s.signIn(OTHER,{}, {email:'owner@example.test',email_verified:true})).status,403);
  assert.equal((await s.signIn(OTHER,{name:'Dave'})).status,403);
  assert.equal((await s.signIn(OWNER,{},{},foreignKey)).status,401);
  assert.equal((await s.signIn(OWNER,{},{aud:'other.app'})).status,401);
  assert.equal((await s.signIn(OWNER,{},{nonce:'f'.repeat(64)})).status,401);
  assert.equal(s.local.prepare("SELECT COUNT(*) n FROM staff_profiles WHERE role='admin'").get().n,0);
});
test('a single-use invitation makes exactly one admin; reuse, forgery and expiry fail', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session;
  const inv=await s.post('invite',{},sup);
  const code=inv.link.split('/i/')[1];
  assert.match(inv.link,/^https:\/\/lam-bug-relay\.yoelcohen069\.workers\.dev\/i\/[0-9a-f]{64}$/);
  assert.equal((await s.signIn(OTHER,{invite:'0'.repeat(64)})).status,403);
  const joined=await s.signIn(OTHER,{invite:code,name:'Raphaël'});
  assert.equal(joined.status,200);
  assert.equal((await s.signIn(THIRD,{invite:code})).status,403);
  const later=(await s.post('invite',{},sup)).link.split('/i/')[1];
  s.t.value+=86401;
  assert.equal((await s.signIn(THIRD,{invite:later})).status,403);
  const list=await s.post('admins',{},joined.session);
  assert.deepEqual(list.admins.map(a=>[a.name,a.role,a.removable]),[['Dave','supervisor',false],['Raphaël','admin',false]]);
  assert.equal(list.admins[1].invited_by,'Dave');
  assert.deepEqual(list.invites,[]);
});
test('only the supervisor invites or removes, and the supervisor can never be removed', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session;
  const code=(await s.post('invite',{},sup)).link.split('/i/')[1];
  const admin=(await s.signIn(OTHER,{invite:code})).session;
  assert.equal((await s.post('invite',{},admin)).status,403);
  const list=(await s.post('admins',{},sup)).admins;
  const supId=list.find(a=>a.role==='supervisor').id, adminId=list.find(a=>a.role==='admin').id;
  assert.equal((await s.post('remove-admin',{id:supId},admin)).status,403);
  assert.equal((await s.post('remove-admin',{id:supId},sup)).status,404);
  assert.equal((await s.post('remove-admin',{id:adminId},sup)).status,200);
  assert.equal((await s.post('me',{},admin)).status,401);
  assert.equal((await s.signIn(OTHER)).status,403);
  assert.equal((await s.post('me',{},sup)).role,'supervisor');
});
test('Apple key outage is unavailable, not a refusal; sign-out ends the session', async()=>{
  const s=setup();
  s.keys.outage=true;
  assert.equal((await s.signIn(OWNER)).status,503);
  s.keys.outage=false;
  const r=await s.signIn(OWNER);
  assert.equal((await s.post('sign-out',{},r.session)).status,200);
  assert.equal((await s.post('me',{},r.session)).status,401);
});
test('names are cleaned and never used for access', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session;
  assert.equal((await s.post('rename',{name:"<script>"},sup)).status,400);
  assert.equal((await s.post('rename',{name:"x'; DROP TABLE staff_profiles;--"},sup)).status,400);
  assert.equal((await s.post('rename',{name:'Dave Cohen'},sup)).status,200);
  assert.equal((await s.post('me',{},sup)).name,'Dave Cohen');
});
test('weekly guard: 10 reports pass, the 11th waits 24 h; trusted supervisor device is never held', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session, now=s.t.value;
  const dev='b'.repeat(32), mine='c'.repeat(32);
  s.local.exec(`INSERT INTO devices(id,expires_at) VALUES ('${dev}',${now+1e6}),('${mine}',${now+1e6})`);
  const req=(device,id)=>new Request('https://x/v1/reports',{method:'POST',headers:{'x-lam-device':device,'idempotency-key':id}});
  for (let i=0;i<10;i++) {
    assert.equal(await reportGuard(req(dev,'id'+i),s.env,now),null);
    s.local.prepare('INSERT INTO reports VALUES (?,?,0,?,?)').run(dev,'id'+i,now-100+i,'sent');
  }
  const held=await reportGuard(req(dev,'new'),s.env,now);
  assert.equal(held.status,429);
  assert.equal(held.headers.get('retry-after'),'86400');
  assert.equal((await held.json()).status,'report_limit');
  assert.equal(await reportGuard(req(dev,'id3'),s.env,now),null, 'idempotent resend of a stored report is not held');
  assert.equal((await reportGuard(req(dev,'new'),s.env,now+3600)).headers.get('retry-after'),String(86400-3600));
  assert.equal(await reportGuard(req(dev,'new'),s.env,now+86401),null, 'after 24 h the count restarts');
  assert.equal((await s.post('trust-device',{installation:'d'.repeat(32)},sup)).status,404);
  assert.equal((await s.post('trust-device',{installation:mine},sup)).status,200);
  for (let i=0;i<15;i++) s.local.prepare('INSERT INTO reports VALUES (?,?,0,?,?)').run(mine,'m'+i,now,'sent');
  assert.equal(await reportGuard(req(mine,'x'),s.env,now),null);
  const limits=await s.post('limits',{},sup);
  assert.equal(limits.blocked.length,1);
});

test('Staff reads what the reporter stored, and the agent gets it as data only on request', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session, now=s.t.value;
  const dev='e'.repeat(32), id='3fe5df19-521f-438e-851d-1683dcf55593';
  const req=new Request('https://x/v1/reports',{method:'POST',headers:{'x-lam-device':dev,'idempotency-key':id}});
  const body=new TextEncoder().encode(JSON.stringify({description:'Le bouton reste gris',reporter_name:'Dave',build:'3.1.3 (1254)',
    model:'iPhone15,2',screenshots:['iVBORw0KGgo='],sent_by_user:true,screenshots_approved:true}));
  await keepReportContent(body,req,s.env,now);
  assert.equal(s.local.prepare('SELECT COUNT(*) n FROM report_contents').get().n,0,'nothing kept before the reporter stored it');
  s.local.prepare("INSERT INTO reports VALUES (?,?,0,?,'sent')").run(dev,id,now);
  await keepReportContent(body,req,s.env,now);
  const got=await s.post('report',{id,installation:dev},sup);
  assert.equal(got.report.description,'Le bouton reste gris');
  assert.deepEqual(got.report.captures,['iVBORw0KGgo=']);
  assert.equal((await s.post('agents',{},sup)).claude,false);
  assert.equal((await s.post('ask-agent',{id,installation:dev,agent:'claude'},sup)).status,409);
  s.env.ANTHROPIC_API_KEY='test-key';
  const reply=await s.post('ask-agent',{id,installation:dev,agent:'claude'},sup);
  assert.equal(reply.reply,'Résumé Claude');
  const [, sent, headers]=s.agentCalls[0];
  assert.equal(sent.model,'claude-opus-5-5');
  assert.equal(headers['anthropic-version'],'2026-10-21');
  assert.equal(sent.messages[0].content[0].type,'image');
  assert.match(sent.messages[0].content[1].text,/<signalement>\nLe bouton reste gris\n<\/signalement>/);
  s.env.OPENAI_API_KEY='test-key';
  assert.equal((await s.post('ask-agent',{id,installation:dev,agent:'chatgpt'},sup)).reply,'Résumé ChatGPT');
  assert.equal((await s.post('report',{id:'00000000-0000-4000-8000-000000000000',installation:dev},sup)).status,404);
  assert.equal((await s.post('report',{id:"x' OR 1=1 --",installation:dev},sup)).status,400);
  assert.equal((await s.post('report',{id,installation:dev})).status,401);
});

test('only the supervisor empties the report trash, with an explicit confirmation', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session, now=s.t.value;
  const code=(await s.post('invite',{},sup)).link.split('/i/')[1];
  const admin=(await s.signIn(OTHER,{invite:code})).session;
  s.local.prepare("INSERT INTO reports VALUES ('d','i',0,?,'sent')").run(now);
  s.local.prepare("INSERT INTO report_contents VALUES ('d','i',?,'x','','b','m')").run(now);
  assert.equal((await s.post('purge-reports',{confirm:'supprimer'},admin)).status,403);
  assert.equal((await s.post('purge-reports',{},sup)).status,400);
  assert.equal((await s.post('purge-reports',{confirm:'supprimer'},sup)).code,'purged');
  assert.equal(s.local.prepare('SELECT (SELECT COUNT(*) FROM reports)+(SELECT COUNT(*) FROM report_contents) n').get().n,0);
});

test('deleting a report removes it from Slack and from the server; delete-all does it for every report', async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session, now=s.t.value;
  s.env.SLACK_BOT_TOKEN='xoxb-test'; s.env.LAM_SLACK_CHANNEL='C0TESTCHAN1';
  const dev='f'.repeat(32), a='3fe5df19-521f-438e-851d-1683dcf55593', b='4fe5df19-521f-438e-851d-1683dcf55593';
  for (const id of [a,b]) {
    s.local.prepare("INSERT INTO reports VALUES (?,?,0,?,'sent')").run(dev,id,now);
    s.local.prepare("INSERT INTO report_contents VALUES (?,?,?,'x','','b','m')").run(dev,id,now);
  }
  s.local.prepare("INSERT INTO report_slack VALUES (?,?,'1734.5678','[]')").run(dev,a);
  s.local.prepare("INSERT INTO report_slack VALUES (?,?,NULL,'[\"F0ABCDEF1\",\"F0ABCDEF2\"]')").run(dev,b);
  const code=(await s.post('invite',{},sup)).link.split('/i/')[1];
  const admin=(await s.signIn(OTHER,{invite:code})).session;
  assert.equal((await s.post('delete-report',{id:a,installation:dev},admin)).status,403);
  const one=await s.post('delete-report',{id:a,installation:dev},sup);
  assert.deepEqual([one.code,one.slack_misses],['deleted',0]);
  assert.deepEqual(s.agentCalls.filter(c=>c[0]==='slack').map(c=>[c[1],c[2].ts??c[2].file]),[['chat.delete','1734.5678']]);
  assert.equal(s.local.prepare('SELECT COUNT(*) n FROM reports WHERE id=?').get(a).n,0);
  for (const f of ['F0ABCDEF1','F0ABCDEF2'])
    s.slack.shares[f]={private:{C0TESTCHAN1:[{ts:'1735.6789'}],C0OTHER99:[{ts:'1735.9999'}]}};
  const all=await s.post('purge-reports',{confirm:'supprimer'},sup);
  assert.deepEqual([all.deleted,all.remaining,all.slack_misses],[1,0,0]);
  assert.deepEqual(s.agentCalls.filter(c=>c[0]==='slack').slice(1).map(c=>[c[1],c[2].ts??c[2].file]),
    [['files.info','F0ABCDEF1'],['files.info','F0ABCDEF2'],['chat.delete','1735.6789'],
      ['files.delete','F0ABCDEF1'],['files.delete','F0ABCDEF2']]);
  assert.equal(s.local.prepare('SELECT (SELECT COUNT(*) FROM report_contents)+(SELECT COUNT(*) FROM report_slack) n').get().n,0);
});

test('Slack lookup failures keep the report and its files available for retry',async()=>{
  const s=setup(), sup=(await s.signIn(OWNER)).session, dev='f'.repeat(32);
  const id='4fe5df19-521f-438e-851d-1683dcf55593', file='F0ABCDEF1';
  s.env.SLACK_BOT_TOKEN='xoxb-test'; s.env.LAM_SLACK_CHANNEL='C0TESTCHAN1';
  s.local.prepare("INSERT INTO reports VALUES (?,?,0,?,'sent')").run(dev,id,s.t.value);
  s.local.prepare('INSERT INTO report_slack VALUES (?,?,NULL,?)').run(dev,id,JSON.stringify([file]));
  const body={id,installation:dev};
  assert.equal((await s.post('delete-report',body,sup)).code,'slack_incomplete');
  assert.deepEqual(s.agentCalls.filter(c=>c[0]==='slack').map(c=>c[1]),['files.info']);
  assert.equal(s.local.prepare('SELECT COUNT(*) n FROM reports').get().n,1);
  s.slack.shares[file]={private:{C0TESTCHAN1:[{ts:'1735.6789'}]}};
  s.slack.failFile=file;
  assert.equal((await s.post('delete-report',body,sup)).code,'slack_incomplete');
  assert.equal(s.local.prepare('SELECT ts FROM report_slack').get().ts,'1735.6789');
  assert.equal(s.local.prepare('SELECT COUNT(*) n FROM reports').get().n,1);
  s.slack.failFile=null;
  assert.equal((await s.post('delete-report',body,sup)).code,'deleted');
  assert.equal(s.local.prepare('SELECT COUNT(*) n FROM reports').get().n,0);
});
