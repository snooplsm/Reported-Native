import { createHash, createSign } from 'node:crypto';
import { createReadStream, readFileSync, writeFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';

const properties = readFileSync(resolve('native/gradle.properties'),'utf8');
const versionCode = Number(properties.match(/^reported\.versionCode=(\d+)$/m)?.[1]);
const versionName = properties.match(/^reported\.versionName=(.+)$/m)?.[1]?.trim();
if (!Number.isInteger(versionCode) || !versionName) throw new Error('Release version not found.');
if (!process.argv.includes(`--publish-production-${versionCode}`)) throw new Error('Explicit production confirmation is required.');
const hashArg = process.argv.indexOf('--verified-sha256');
const expectedHash = hashArg >= 0 ? process.argv[hashArg+1]?.toLowerCase() : undefined;
if (!expectedHash || !/^[0-9a-f]{64}$/.test(expectedHash)) throw new Error('Supply the SHA-256 from the offline release verification with --verified-sha256.');
const releaseNoteArg = process.argv.indexOf('--release-notes');
const releaseNotes = releaseNoteArg >= 0 ? process.argv[releaseNoteArg+1] : undefined;
if (!releaseNotes || releaseNotes.length>500) throw new Error('Supply release notes (up to 500 characters) with --release-notes.');
const bundle = resolve('native/androidApp/build/outputs/bundle/release/androidApp-release.aab');
const hash = createHash('sha256').update(readFileSync(bundle)).digest('hex');
if (hash !== expectedHash) throw new Error('Bundle differs from the verified release candidate.');
const statePath = resolve(`native/build/production-${versionCode}-publish.json`);
const state = existsSync(statePath) ? JSON.parse(readFileSync(statePath,'utf8')) : { versionCode, sha256:hash };
if (state.versionCode !== versionCode || state.sha256 !== hash) throw new Error('Existing edit is for another release artifact.');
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
  if(production?.releases?.some(r=>r.versionCodes?.some(v=>Number(v)>=versionCode))) throw new Error('This or a newer production build exists; refusing to overwrite.');
  console.log('Existing production track:',JSON.stringify(production));
  if(!state.uploaded) {
    const bundles=await json(editBase+'/bundles');
    const existingBundle = bundles.bundles?.find(b=>Number(b.versionCode)===versionCode);
    if(existingBundle) {
      if(existingBundle.sha256?.toLowerCase()!==hash) throw new Error('Play already has this version with a different bundle hash.');
      state.uploaded=true;
    }
    else {
      console.log('Uploading verified signed AAB...');
      const uploaded=await request(`https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/cab.reported.nyc/edits/${state.editId}/bundles?uploadType=media`,'POST',createReadStream(bundle),{'Content-Type':'application/octet-stream'});
      if(Number(uploaded.versionCode)!==versionCode) throw new Error(`Uploaded version does not match ${versionCode}.`);
      if(uploaded.sha256?.toLowerCase()!==hash) throw new Error('Play returned an unexpected bundle hash.');
      state.uploaded=true;
      state.bundle=uploaded;
    }
    save();
    console.log(`Bundle ${versionCode} uploaded and accepted.`);
  }
  const release={track:'production',releases:[{name:`${versionName} (${versionCode})`,versionCodes:[String(versionCode)],status:'completed',releaseNotes:[{language:'en-US',text:releaseNotes}]}]};
  state.track=await json(editBase+'/tracks/production','PUT',release); save();
  console.log('Validating production edit...');
  await json(editBase+':validate','POST');
  state.validated=true; save();
  console.log('Validation passed. Submitting production release without cancelling any existing review...');
  state.commit=await json(editBase+':commit?changesNotSentForReview=false&changesInReviewBehavior=ERROR_IF_IN_REVIEW','POST');
  state.committed=true; state.committedAt=new Date().toISOString(); save();
  console.log('Production release committed:',JSON.stringify({version:versionName,versionCode,track:state.track,committedAt:state.committedAt}));
} catch(error) {
  state.lastError=error.message; save();
  throw error;
}
