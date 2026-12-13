import { createHash, createSign } from 'node:crypto';
import { createReadStream, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';

if (!process.argv.includes('--publish-production-106')) throw new Error('Explicit production confirmation is required.');
const bundle = resolve('native/androidApp/build/outputs/bundle/release/androidApp-release.aab');
const expectedHash = '831f66ca5031078fda2378aee029a1dbe7febd2dd9d52b069cf8f8376a79beca';
const hash = createHash('sha256').update(readFileSync(bundle)).digest('hex');
if (hash !== expectedHash) throw new Error('Bundle differs from the verified release candidate.');
const statePath = resolve('native/build/production-106-publish.json');
const state = existsSync(statePath) ? JSON.parse(readFileSync(statePath,'utf8')) : { versionCode:106, sha256:hash };
if (state.committed) throw new Error('This release was already committed. Inspect its status instead of publishing again.');
const save = () => writeFileSync(statePath,JSON.stringify(state,null,2)+'\n');
const account = JSON.parse(process.env.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON);
const b64 = value => Buffer.from(JSON.stringify(value)).toString('base64url');
const now = Math.floor(Date.now()/1000);
const assertion = `${b64({alg:'RS256',typ:'JWT'})}.${b64({iss:account.client_email,scope:'https://www.googleapis.com/auth/androidpublisher',aud:'https://oauth2.googleapis.com/token',iat:now,exp:now+3600})}`;
const signature = createSign('RSA-SHA256').update(assertion).sign(account.private_key,'base64url');
const response = await fetch('https://oauth2.googleapis.com/token',{method:'POST',body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:`${assertion}.${signature}`})});
const auth = await response.json();
if(!response.ok) throw new Error(`Authentication failed: ${auth.error}`);
const base = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/cab.reported.nyc';
async function request(url,method='GET',body,headers={}) {
  const response = await fetch(url,{method,headers:{Authorization:`Bearer ${auth.access_token}`,...headers},...(body!==undefined?{body}:{}),...(body?.pipe?{duplex:'half'}:{}),signal:AbortSignal.timeout(900_000)});
  const text = await response.text();
  let data;
  try { data=JSON.parse(text); } catch { data={message:text.slice(0,300)}; }
  if(!response.ok) throw new Error(`Play API ${response.status}: ${data.error?.message??data.message}`);
  return data;
}
const json = (url,method='GET',data) => request(url,method,data===undefined?undefined:JSON.stringify(data),{'Content-Type':'application/json'});
try {
  if(!state.editId) { const edit=await json(base+'/edits','POST',{}); state.editId=edit.id; save(); }
  const editBase = `${base}/edits/${state.editId}`;
  const tracks=await json(editBase+'/tracks');
  const production=tracks.tracks?.find(t=>t.track==='production');
  if(production?.releases?.some(r=>r.versionCodes?.some(v=>Number(v)>106))) throw new Error('A newer production build exists; refusing to downgrade.');
  console.log('Existing production track:',JSON.stringify(production));
  if(!state.uploaded) {
    const bundles=await json(editBase+'/bundles');
    if(bundles.bundles?.some(b=>Number(b.versionCode)===106)) state.uploaded=true;
    else {
      console.log('Uploading verified signed AAB (191.6 MB)...');
      const uploaded=await request(`https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/cab.reported.nyc/edits/${state.editId}/bundles?uploadType=media`,'POST',createReadStream(bundle),{'Content-Type':'application/octet-stream'});
      if(Number(uploaded.versionCode)!==106) throw new Error('Uploaded version does not match 106.');
      if(uploaded.sha256?.toLowerCase()!==hash) throw new Error('Play returned an unexpected bundle hash.');
      state.uploaded=true;
      state.bundle=uploaded;
    }
    save();
    console.log('Bundle 106 uploaded and accepted.');
  }
  const release={track:'production',releases:[{name:'3.0.16 (106)',versionCodes:['106'],status:'completed',releaseNotes:[{language:'en-US',text:'Improved photo and video uploads, with automatic compression for large files while preserving supported location and capture-time metadata. Added storage checks and maintenance-mode messaging. Improved viewing photos and managing pending reports.'}]}]};
  state.track=await json(editBase+'/tracks/production','PUT',release); save();
  console.log('Validating production edit...');
  await json(editBase+':validate','POST');
  state.validated=true; save();
  console.log('Validation passed. Submitting production release without cancelling any existing review...');
  state.commit=await json(editBase+':commit?changesNotSentForReview=false&changesInReviewBehavior=ERROR_IF_IN_REVIEW','POST');
  state.committed=true; state.committedAt=new Date().toISOString(); save();
  console.log('Production release committed:',JSON.stringify({version:'3.0.16',versionCode:106,track:state.track,committedAt:state.committedAt}));
} catch(error) {
  state.lastError=error.message; save();
  throw error;
}
