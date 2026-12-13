import { createSign } from 'node:crypto';

const account = JSON.parse(process.env.GOOGLE_PLAY_SERVICE_ACCOUNT_JSON);
const b64 = value => Buffer.from(JSON.stringify(value)).toString('base64url');
async function token(scope) {
  const now = Math.floor(Date.now() / 1000);
  const body = `${b64({alg:'RS256',typ:'JWT'})}.${b64({iss:account.client_email,scope,aud:'https://oauth2.googleapis.com/token',iat:now,exp:now+3600})}`;
  const signature = createSign('RSA-SHA256').update(body).sign(account.private_key,'base64url');
  const response = await fetch('https://oauth2.googleapis.com/token', {method:'POST',body:new URLSearchParams({grant_type:'urn:ietf:params:oauth:grant-type:jwt-bearer',assertion:`${body}.${signature}`})});
  const data = await response.json();
  if (!response.ok) throw new Error(`Token request failed (${response.status}): ${data.error}`);
  return data.access_token;
}
const playToken = await token('https://www.googleapis.com/auth/androidpublisher');
const base = 'https://androidpublisher.googleapis.com/androidpublisher/v3/applications/cab.reported.nyc';
async function play(path, method='GET') {
  const response = await fetch(base+path,{method,headers:{Authorization:`Bearer ${playToken}`,'Content-Type':'application/json'},...(method==='POST'?{body:'{}'}:{})});
  if (method==='DELETE' && response.ok) return;
  const data = await response.json();
  if (!response.ok) throw new Error(`Play API ${response.status}: ${data.error?.message}`);
  return data;
}
const edit = await play('/edits','POST');
try {
  const tracks = await play(`/edits/${edit.id}/tracks`);
  const bundles = await play(`/edits/${edit.id}/bundles`);
  console.log(JSON.stringify({tracks:tracks.tracks,bundleVersions:bundles.bundles?.map(b=>b.versionCode)},null,2));
} finally {
  await play(`/edits/${edit.id}`,'DELETE');
}
try {
  const access = await token('https://www.googleapis.com/auth/firebase.remoteconfig');
  const response = await fetch('https://firebaseremoteconfig.googleapis.com/v1/projects/reported-219c6/remoteConfig',{headers:{Authorization:`Bearer ${access}`}});
  const config = await response.json();
  console.log(JSON.stringify({remoteConfigStatus:response.status,parameters:Object.fromEntries(['reported_parse_server_url','reported_read_only','reported_media_upload_max_mb'].map(key=>[key,config.parameters?.[key]??null]))},null,2));
} catch(error) {
  console.log(`Remote Config verification unavailable: ${error.message}`);
}
