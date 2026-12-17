const enc = new TextEncoder();
const dec = new TextDecoder('utf-8', { fatal: true });
const hex = bytes => Array.from(new Uint8Array(bytes), x => x.toString(16).padStart(2, '0')).join('');
const random = (length = 32) => hex(crypto.getRandomValues(new Uint8Array(length)));
const hash = async input => hex(await crypto.subtle.digest('SHA-256', enc.encode(input)));
const hexString = (value, n) => typeof value === 'string' && value.length === n && /^[0-9a-f]+$/.test(value);
const appleKeyURL = 'https://appleid.apple.com/auth/keys';
const audience = 'com.localagentllm.apple';
const ttl = 180, enrollTtl = 600, sessionTtl = 600, reportTtl = 14 * 86400;
const routes = new Set(['/v1/staff/challenge','/v1/staff/sign-in','/v1/staff/activate','/v1/staff/reports','/v1/staff/block','/v1/staff/sign-out']);
const signedAppleEmail = claims => claims.email_verified === true || claims.email_verified === 'true';
const verifiedSubject = value => typeof value === 'string' && /^[A-Za-z0-9._-]{8,255}$/.test(value);
const acceptableMail = value => typeof value === 'string' && value.length <= 254 && /^[!-~]+@[!-~]+$/.test(value);
const json = (status, code, rest) => new Response(JSON.stringify({code, ...rest}), {
  status, headers: {'content-type':'application/json; charset=utf-8','cache-control':'no-store','x-content-type-options':'nosniff'}
});
const requireKeys = (body, keys) => body && !Array.isArray(body) && typeof body === 'object' &&
  Object.keys(body).length === keys.length && keys.every(k => Object.hasOwn(body,k));
const stmt = (db, query, ...args) => db.prepare(query).bind(...args);
const changes = result => result?.meta?.changes === 1;
const b64 = str => Uint8Array.from(atob(str.replace(/-/g,'+').replace(/_/g,'/')), x => x.charCodeAt(0));
const safePart = str => /^[A-Za-z0-9_-]+$/.test(str);
const same = (a,b) => {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;
  let diff=0; for(let i=0;i<a.length;i++) diff |= a.charCodeAt(i)^b.charCodeAt(i);
  return diff === 0;
};
async function boundedJSON(stream, max) {
  if (!stream) throw new Error('invalid_json');
  const reader = stream.getReader(), chunks=[];
  let size=0;
  try {
    for (;;) {
      const {done,value}=await reader.read();
      if (done) break;
      size+=value.length;
      if (size>max) { await reader.cancel(); throw new Error('body_too_large'); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes=new Uint8Array(size);
  let offset=0; for(const chunk of chunks) { bytes.set(chunk,offset); offset+=chunk.length; }
  return JSON.parse(dec.decode(bytes));
}
function makeKeyLoader(fetchImpl) {
  let cache=null;
  return async (kid,t) => {
    if (!cache || cache.expires <= t || (!cache.keys.has(kid) && cache.refreshAfter <= t)) {
      const abort=new AbortController(), timer=setTimeout(()=>abort.abort(),3500);
      try {
        // Workers rejects redirect:'error' unless fetch_redirect_error is set. A redirect
        // answered with 'manual' is not ok (3xx), so it is still refused below.
        const response=await fetchImpl(appleKeyURL,{redirect:'manual',signal:abort.signal,headers:{accept:'application/json'}});
        if (!response.ok) throw new Error('apple_keys');
        const result=await boundedJSON(response.body,32768), keys=new Map();
        if (!Array.isArray(result.keys) || result.keys.length > 12) throw new Error('apple_keys');
        for (const key of result.keys) {
          if (key.kty==='RSA' && key.use==='sig' && key.alg==='RS256' && typeof key.kid==='string' &&
              /^[a-zA-Z0-9_-]{1,64}$/.test(key.kid) && typeof key.n==='string' && safePart(key.n) &&
              b64(key.n).length >= 256 && typeof key.e==='string' && key.e==='AQAB') {
            if (keys.has(key.kid)) throw new Error('apple_keys');
            keys.set(key.kid,await crypto.subtle.importKey('jwk',key,{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['verify']));
          }
        }
        if (!keys.size) throw new Error('apple_keys');
        cache={keys,expires:t+3600,refreshAfter:t+60};
      } finally { clearTimeout(timer); }
    }
    return cache.keys.get(kid);
  };
}
// Temporary diagnostic: one counter per reason, nothing else (no token, address,
// Apple identifier or report content). Silent when the staff_diag table is absent.
async function note(db,reason) {
  try { await stmt(db,'INSERT INTO staff_diag(reason,n) VALUES (?,1) ON CONFLICT(reason) DO UPDATE SET n=n+1',reason).run(); }
  catch {}
}
// Returns {claims} or {reason}. Failing to fetch Apple's keys is an outage, not an identity refusal.
async function verify(token, nonce, t, loadKey) {
  if (typeof token!=='string' || token.length>12000) return {reason:'token_malformed'};
  let head,body,sig,header;
  try {
    const parts=token.split('.');
    if (parts.length!==3 || !parts.every(safePart)) return {reason:'token_malformed'};
    [head,body,sig]=parts; header=JSON.parse(dec.decode(b64(head)));
  } catch { return {reason:'token_malformed'}; }
  if (!requireKeys(header,Object.hasOwn(header,'typ')?['kid','alg','typ']:['kid','alg']) ||
      (header.typ !== undefined && header.typ !== 'JWT') || header.alg!=='RS256' ||
      typeof header.kid!=='string' || !/^[a-zA-Z0-9_-]{1,64}$/.test(header.kid)) return {reason:'token_header'};
  let key;
  try { key=await loadKey(header.kid,t); } catch { return {reason:'keys_unavailable'}; }
  if (!key) return {reason:'unknown_key'};
  try {
    if (!(await crypto.subtle.verify('RSASSA-PKCS1-v1_5',key,b64(sig),enc.encode(head+'.'+body)))) return {reason:'bad_signature'};
    const claims=JSON.parse(dec.decode(b64(body)));
    if (claims.iss!=='https://appleid.apple.com' || claims.aud!==audience) return {reason:'wrong_issuer_or_app'};
    if (!verifiedSubject(claims.sub)) return {reason:'bad_subject'};
    if (!Number.isSafeInteger(claims.iat) || claims.iat < t-ttl-45 || claims.iat > t+30 ||
        !Number.isSafeInteger(claims.exp) || claims.exp <= t ||
        (claims.nbf !== undefined && (!Number.isSafeInteger(claims.nbf) || claims.nbf > t))) return {reason:'stale_token'};
    if (!same(claims.nonce,nonce)) return {reason:'nonce_mismatch'};
    return {claims};
  } catch { return {reason:'bad_signature'}; }
}
async function issue(db,sub,t) {
  const bearer=random();
  await stmt(db,`INSERT INTO staff_sessions(digest,subject,owner_ref,expires_at)
    SELECT ?,subject,approved_reference,? FROM staff_owner WHERE id=1 AND subject=?`,
    await hash(bearer),t+sessionTtl,sub).run().then(result=>{
      if(!changes(result)) throw new Error('owner_revoked');
    });
  return json(200,'authorized',{session:bearer});
}
async function session(req,db,t) {
  const bearer=req.headers.get('authorization')?.match(/^Bearer ([0-9a-f]{64})$/)?.[1];
  if (!bearer) return null;
  const digest=await hash(bearer);
  const row=await stmt(db,`SELECT s.subject FROM staff_sessions s JOIN staff_owner o ON o.id=1 AND o.subject=s.subject AND o.approved_reference=s.owner_ref
    WHERE s.digest=? AND s.expires_at>?`,digest,t).first();
  return row ? {digest,sub:row.subject} : null;
}
export async function assertReportNotBlocked(db, device) {
  return !(await stmt(db,'SELECT 1 AS blocked FROM staff_blocks WHERE device=?',device).first());
}
export function createStaffWorker({fetchImpl=fetch,now=()=>Math.floor(Date.now()/1000)}={}) {
  const loadKey=makeKeyLoader(fetchImpl);
  return {
    async fetch(req,env) {
      const url=new URL(req.url);
      if (env.LAM_STAFF_ENABLED!=='1' || !env.DB || !env.STAFF_LIMIT || !acceptableMail(env.LAM_STAFF_OWNER_EMAIL) ||
          !/^[a-z0-9.-]+$/.test(env.LAM_STAFF_HOST||'') || url.host!==env.LAM_STAFF_HOST ||
          url.protocol!=='https:' || url.search || req.method!=='POST' || !routes.has(url.pathname) ||
          req.headers.has('origin') || !(req.headers.get('content-type')||'').startsWith('application/json'))
        return json(404,'unavailable');
      const ip=req.headers.get('cf-connecting-ip');
      if (!ip || !/^[0-9A-Fa-f:.]{3,48}$/.test(ip)) return json(404,'unavailable');
      try {
        if (!(await env.STAFF_LIMIT.limit({key:ip})).success) return json(429,'rate_limited');
        let data;
        try { data=await boundedJSON(req.body,14000); } catch { return json(400,'bad_request'); }
        const t=now(), db=env.DB;
        if (url.pathname==='/v1/staff/challenge') {
          if (!requireKeys(data,[])) return json(400,'bad_request');
          const nonce=random();
          await stmt(db,'INSERT INTO staff_challenges(digest,expires_at) VALUES (?,?)',await hash(nonce),t+ttl).run();
          return json(200,'challenge',{nonce});
        }
        if (url.pathname==='/v1/staff/sign-in') {
          if (!requireKeys(data,['nonce','identity_token']) || !hexString(data.nonce,64)) return json(400,'bad_request');
          const digest=await hash(data.nonce);
          if (!(await stmt(db,'SELECT 1 AS present FROM staff_challenges WHERE digest=? AND expires_at>?',digest,t).first())) {
            await note(db,'challenge_expired');
            return json(401,'challenge_expired');
          }
          const checked=await verify(data.identity_token,data.nonce,t,loadKey);
          if (checked.reason==='keys_unavailable') { await note(db,checked.reason); return json(503,'unavailable'); }
          if (!checked.claims) { await note(db,checked.reason); return json(401,'denied'); }
          if (!changes(await stmt(db,'DELETE FROM staff_challenges WHERE digest=? AND expires_at>?',digest,t).run())) {
            await note(db,'challenge_reused');
            return json(401,'denied');
          }
          const token=checked.claims;
          const owner=await stmt(db,'SELECT subject FROM staff_owner WHERE id=1').first();
          if (owner) {
            const match=same(owner.subject,token.sub);
            await note(db,match?'owner_signed_in':'not_owner');
            return match ? await issue(db,token.sub,t) : json(403,'denied');
          }
          if (!signedAppleEmail(token) || token.is_private_email===true || token.is_private_email==='true' ||
              !acceptableMail(token.email)) { await note(db,'email_not_shared_or_unverified'); return json(403,'denied'); }
          if (!same(token.email.toLowerCase(),env.LAM_STAFF_OWNER_EMAIL.toLowerCase())) { await note(db,'email_mismatch'); return json(403,'denied'); }
          const reference=random(16), proof=random();
          const inserted=await stmt(db,`INSERT INTO staff_enrollments(reference,proof_digest,subject,expires_at)
            SELECT ?,?,?,? WHERE NOT EXISTS(SELECT 1 FROM staff_owner WHERE id=1)`,
            reference,await hash(proof),token.sub,t+enrollTtl).run();
          await note(db,changes(inserted)?'pending_created':'retry_sign_in');
          return changes(inserted) ? json(202,'pending',{reference,pending_proof:proof}) : json(409,'retry_sign_in');
        }
        if (url.pathname==='/v1/staff/activate') {
          if (!requireKeys(data,['pending_proof']) || !hexString(data.pending_proof,64)) return json(400,'bad_request');
          const digest=await hash(data.pending_proof);
          const pending=await stmt(db,'SELECT subject,reference FROM staff_enrollments WHERE proof_digest=? AND expires_at>?',digest,t).first();
          if (!pending) return json(401,'denied');
          const owner=await stmt(db,'SELECT subject,approved_reference FROM staff_owner WHERE id=1').first();
          if (!owner) return json(202,'pending');
          if (!same(owner.subject,pending.subject) || !same(owner.approved_reference,pending.reference) ||
              !changes(await stmt(db,'DELETE FROM staff_enrollments WHERE proof_digest=? AND expires_at>?',digest,t).run()))
            return json(403,'denied');
          return await issue(db,owner.subject,t);
        }
        const auth=await session(req,db,t);
        if (!auth) return json(401,'denied');
        if (url.pathname==='/v1/staff/sign-out') {
          if (!requireKeys(data,[])) return json(400,'bad_request');
          await stmt(db,'DELETE FROM staff_sessions WHERE digest=?',auth.digest).run();
          return json(200,'signed_out');
        }
        if (url.pathname==='/v1/staff/reports') {
          if (!requireKeys(data,[])) return json(400,'bad_request');
          const records=await stmt(db,`SELECT r.id,r.device,r.created_at,r.state,
            EXISTS(SELECT 1 FROM staff_blocks b WHERE b.device=r.device) AS blocked
            FROM reports r JOIN staff_owner o ON o.id=1 AND o.subject=?
            WHERE r.state='sent' AND r.created_at>? ORDER BY r.created_at DESC,r.id LIMIT 30`,auth.sub,t-reportTtl).all();
          return json(200,'reports',{reports:records.results.map(r=>({...r,blocked:r.blocked===1}))});
        }
        if (!requireKeys(data,['installation','blocked']) || !hexString(data.installation,32) ||
            typeof data.blocked!=='boolean') return json(400,'bad_request');
        if (env.LAM_STAFF_MODERATION_WIRED!=='1') return json(503,'moderation_unavailable');
        if (data.blocked) {
          await stmt(db,`INSERT INTO staff_blocks(device,created_at)
            SELECT ?,? WHERE EXISTS(SELECT 1 FROM staff_owner WHERE id=1 AND subject=?)
            AND EXISTS(SELECT 1 FROM reports WHERE device=? AND state='sent' AND created_at>?)
            ON CONFLICT(device) DO NOTHING`,data.installation,t,auth.sub,data.installation,t-reportTtl).run();
          const row=await stmt(db,'SELECT device FROM staff_blocks WHERE device=?',data.installation).first();
          if (!row) return json(404,'unknown_installation');
        } else {
          await stmt(db,`DELETE FROM staff_blocks WHERE device=? AND EXISTS(
            SELECT 1 FROM staff_owner WHERE id=1 AND subject=?)`,data.installation,auth.sub).run();
        }
        return json(200,'updated');
      } catch { return json(503,'unavailable'); }
    },
    async scheduled(_event,env) {
      if (env.LAM_STAFF_ENABLED!=='1' || !env.DB) return;
      const t=now(), db=env.DB;
      await db.batch(['staff_sessions','staff_challenges','staff_enrollments'].map(table=>
        stmt(db,'DELETE FROM '+table+' WHERE expires_at<=?',t)));
      await stmt(db,'DELETE FROM staff_blocks WHERE NOT EXISTS(SELECT 1 FROM devices WHERE id=staff_blocks.device AND expires_at>?)',t).run();
    }
  };
}
export default createStaffWorker();
