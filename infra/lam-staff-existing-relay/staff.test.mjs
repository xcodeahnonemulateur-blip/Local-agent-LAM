import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { generateKeyPairSync, sign } from 'node:crypto';
import { createStaffWorker, assertReportNotBlocked } from './staff.mjs';

const schema=readFileSync(new URL('./staff-schema.sql',import.meta.url),'utf8');
const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const {privateKey:foreignKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const key={...publicKey.export({format:'jwk'}),kid:'fake-apple-key',use:'sig',alg:'RS256'};
const emailOverride='pilot-owner@example.test', ownerSubject='fake.owner.1234', install='a'.repeat(32);
const reportID='3fe5df19-521f-438e-851d-1683dcf55593';
function setup() {
  const local=new DatabaseSync(':memory:');
  local.exec(schema+`; CREATE TABLE devices(id TEXT,expires_at INTEGER);
     CREATE TABLE reports(id TEXT, device TEXT, created_at INTEGER, state TEXT)`);
  const DB={
    prepare(sql) { return {bind(...args){const s=local.prepare(sql);return {
      async run() {return {meta:{changes:s.run(...args).changes}};},
      async first(){return s.get(...args);},
      async all(){return {results:s.all(...args)};}
    };}}; },
    batch:async statements=>Promise.all(statements.map(s=>s.run()))
  };
  const host='staff-isolated.example.test';
  const env={DB,LAM_STAFF_ENABLED:'1',LAM_STAFF_HOST:host,LAM_STAFF_OWNER_EMAIL:emailOverride,
    STAFF_LIMIT:{limit:async()=>({success:true})}};
  const t={value:1797429600}, keys={outage:null};
  const worker=createStaffWorker({now:()=>t.value,fetchImpl:async(url,params)=>{
    assert.equal(url,'https://appleid.apple.com/auth/keys');
    assert.equal(params.redirect,'manual');
    if (keys.outage==='throw') throw new TypeError('network');
    if (keys.outage==='redirect') return new Response(null,{status:302,headers:{location:'https://elsewhere.invalid/keys'}});
    return Response.json({keys:[key]});
  }});
  function apple(nonce,claims={}, signer=privateKey, header={}) {
    const base= x => Buffer.from(JSON.stringify(x)).toString('base64url');
    const message=base({alg:'RS256',kid:key.kid,...header})+'.'+base({iss:'https://appleid.apple.com',aud:'com.localagentllm.apple',
       iat:t.value,exp:t.value+300,nonce,sub:ownerSubject,email:emailOverride,email_verified:true,...claims});
    return message+'.'+sign('RSA-SHA256',Buffer.from(message),signer).toString('base64url');
  }
  async function post(route,body={},token='',overrides={}) {
    const headers={'content-type':'application/json','cf-connecting-ip':'127.0.0.1',...(token?{authorization:'Bearer '+token}:{}),...overrides};
    const response=await worker.fetch(new Request('https://'+host+'/v1/staff/'+route,{method:'POST',headers,body:JSON.stringify(body)}),env);
    assert.equal(response.headers.get('cache-control'),'no-store');
    return {...await response.json(),status:response.status};
  }
  async function start(claims={},signer,header){
    const c=await post('challenge'), nonce=c.nonce;
    return post('sign-in',{nonce,identity_token:apple(nonce,claims,signer,header)});
  }
  function approve(ref){
    return local.prepare(`INSERT INTO staff_owner(id,subject,approved_reference)
     SELECT 1,subject,reference FROM staff_enrollments WHERE reference=? AND expires_at>? ON CONFLICT(id) DO NOTHING`).run(ref,t.value).changes;
  }
  return {local,DB,env,t,keys,worker,apple,post,start,approve};
}

test('disabled by default, Origin requests and rate limit cannot hit Staff',async()=>{
  const s=setup();
  assert.equal((await s.post('challenge',{},'',{origin:'https://other.invalid'})).status,404);
  s.env.STAFF_LIMIT.limit=async()=>({success:false});
  assert.equal((await s.post('challenge')).status,429);
  delete s.env.LAM_STAFF_ENABLED;
  assert.equal((await s.post('challenge')).status,404);
});
test('unsigned, foreign-signed, invalid audience, issuer, expiration, future nbf and nonce rejected',async()=>{
  const s=setup();
  for(const [claims,signer,header] of [
    [{aud:'other.audience'}],[{iss:'https://fake.example.test'}],[{exp:s.t.value-1}],
    [{nbf:s.t.value+1}],[{nonce:'f'.repeat(64)}],[{},foreignKey],[{},undefined,{alg:'none'}]
  ]) assert.equal((await s.start(claims,signer,header)).status,401);
  assert.equal(s.local.prepare('SELECT COUNT(*) AS n FROM staff_owner').get().n,0);
});
test('unknown, hidden and unverified e-mails cannot request activation',async()=>{
  const s=setup();
  for (const claims of [{email:'other@example.test'},{email_verified:false},{is_private_email:true}])
    assert.equal((await s.start(claims)).status,403);
  assert.equal(s.local.prepare('SELECT COUNT(*) AS n FROM staff_enrollments').get().n,0);
});
test('exact verified email alone cannot self authorize and report access needs session',async()=>{
  const s=setup();
  const result=await s.start();
  assert.equal(result.status,202);
  assert.equal(result.session,undefined);
  assert.equal((await s.post('reports')).status,401);
  assert.equal((await s.post('activate',{pending_proof:result.reference})).status,400);
  assert.equal((await s.post('activate',{pending_proof:result.pending_proof})).status,202);
  assert.equal(s.approve('f'.repeat(32)),0);
});
test('operator approval pinned to exact reference; approved exchange consumed once',async()=>{
  const s=setup();
  const rejected=await s.start(), actual=await s.start({email_verified:'true'});
  assert.equal(s.approve(actual.reference),1);
  assert.equal(s.approve(rejected.reference),0);
  assert.equal((await s.post('activate',{pending_proof:rejected.pending_proof})).status,403);
  const [a,b]=await Promise.all([s.post('activate',{pending_proof:actual.pending_proof}),
    s.post('activate',{pending_proof:actual.pending_proof})]);
  assert.equal([a,b].filter(x=>x.session).length,1);
});
test('only enrolled Apple subject can sign in; verified same email is insufficient afterward',async()=>{
  const s=setup(), init=await s.start();
  s.approve(init.reference);
  assert.equal((await s.start({sub:'another.owner.example'})).status,403);
  const owner=await s.start({email:undefined,email_verified:undefined});
  assert.equal(owner.status,200);
  assert.equal((await s.post('reports',{},owner.session)).status,200);
});
test('Apple key outage or redirect is reported as unavailable, keeps the challenge and counts only a reason',async()=>{
  const s=setup();
  s.local.exec(readFileSync(new URL('./staff-diag.sql',import.meta.url),'utf8'));
  const {nonce}=await s.post('challenge');
  const body={nonce,identity_token:s.apple(nonce)};
  for (const outage of ['throw','redirect']) {
    s.keys.outage=outage;
    const r=await s.post('sign-in',body);
    assert.equal(r.status,503);
    assert.equal(r.code,'unavailable');
  }
  assert.equal(s.local.prepare('SELECT COUNT(*) AS n FROM staff_challenges').get().n,1);
  s.keys.outage=null;
  assert.equal((await s.post('sign-in',body)).status,202);
  assert.equal((await s.start({email:'other@example.test'})).status,403);
  const diag=Object.fromEntries(s.local.prepare('SELECT reason,n FROM staff_diag').all().map(r=>[r.reason,r.n]));
  assert.deepEqual(diag,{keys_unavailable:2,pending_created:1,email_mismatch:1});
  assert.deepEqual(s.local.prepare('PRAGMA table_info(staff_diag)').all().map(c=>c.name),['reason','n']);
});
test('challenge expires and a verified token cannot be replayed',async()=>{
  const s=setup();
  const {nonce}=await s.post('challenge');
  const body={nonce,identity_token:s.apple(nonce)};
  assert.equal((await s.post('sign-in',body)).status,202);
  assert.equal((await s.post('sign-in',body)).status,401);
  const expired=await s.post('challenge');
  s.t.value+=181;
  assert.equal((await s.post('sign-in',{nonce:expired.nonce,identity_token:s.apple(expired.nonce)})).status,401);
});
test('only successful reports returned to authorized admin; UUID distinct from installation id',async()=>{
  const s=setup(), init=await s.start();
  s.approve(init.reference);
  const {session}=await s.post('activate',{pending_proof:init.pending_proof});
  const insert=s.local.prepare('INSERT INTO reports VALUES (?,?,?,?)');
  insert.run(reportID,install,s.t.value,'sent');
  insert.run('old',install,s.t.value-14*86400,'sent');
  insert.run('unsent',install,s.t.value,'reserved');
  const {reports}=await s.post('reports',{},session);
  assert.deepEqual(reports,[{id:reportID,device:install,created_at:s.t.value,state:'sent',blocked:false}]);
  assert.equal((await s.post('reports',{},'b'.repeat(64))).status,401);
});
test('block cannot claim success when not wired; authorized reversible action applies only to actual installation',async()=>{
  const s=setup(), init=await s.start();
  s.approve(init.reference);
  const {session}=await s.post('activate',{pending_proof:init.pending_proof});
  s.local.prepare('INSERT INTO reports VALUES (?,?,?,?)').run(reportID,install,s.t.value,'sent');
  assert.equal((await s.post('block',{installation:install,blocked:true},session)).status,503);
  assert.equal(await assertReportNotBlocked(s.DB,install),true);
  s.env.LAM_STAFF_MODERATION_WIRED='1';
  assert.equal((await s.post('block',{installation:install,blocked:true})).status,401);
  assert.equal((await s.post('block',{installation:'b'.repeat(32),blocked:true},session)).status,404);
  assert.equal((await s.post('block',{installation:reportID,blocked:true},session)).status,400);
  assert.equal((await s.post('block',{installation:install,blocked:true},session)).status,200);
  assert.equal(await assertReportNotBlocked(s.DB,install),false);
  assert.equal((await s.post('block',{installation:install,blocked:false},session)).status,200);
  assert.equal(await assertReportNotBlocked(s.DB,install),true);
});
test('revoked owner and expired or signed-out sessions never retrieve reports',async()=>{
  const s=setup(), init=await s.start();
  s.approve(init.reference);
  const {session}=await s.post('activate',{pending_proof:init.pending_proof});
  assert.equal((await s.post('sign-out',{},session)).status,200);
  assert.equal((await s.post('reports',{},session)).status,401);
  const token=(await s.start()).session;
  s.t.value+=600;
  assert.equal((await s.post('reports',{},token)).status,401);
  const live=(await s.start()).session;
  s.local.exec('DELETE FROM staff_owner');
  assert.equal((await s.post('reports',{},live)).status,401);
});
