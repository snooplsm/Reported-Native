import { mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { spawnSync } from 'node:child_process';

const env = { ...process.env };
const required = ['REPORTED_ANDROID_UPLOAD_KEYSTORE_BASE64','REPORTED_ANDROID_UPLOAD_KEY_ALIAS','REPORTED_ANDROID_UPLOAD_KEYSTORE_PASSWORD','REPORTED_PARSE_APPLICATION_ID','REPORTED_PARSE_JAVASCRIPT_KEY','REPORTED_ANDROID_GOOGLE_MAPS_API_KEY'];
for (const name of required) if (!env[name]?.trim()) throw new Error(`Missing required release configuration: ${name}`);
// Production preparation is not a backend cutover. Retain Back4App as the bundled default.
env.REPORTED_PARSE_SERVER_URL = 'https://parseapi.back4app.com';
env.JAVA_HOME ||= 'C:/Program Files/Android/Android Studio/jbr';
env.ANDROID_HOME ||= join(env.LOCALAPPDATA,'Android','Sdk');
const signingDirectory = mkdtempSync(join(tmpdir(),'reported-release-signing-'));
try {
  const keystore = join(signingDirectory,'upload.jks');
  writeFileSync(keystore,Buffer.from(env.REPORTED_ANDROID_UPLOAD_KEYSTORE_BASE64,'base64'),{mode:0o600});
  env.REPORTED_ANDROID_KEYSTORE_PATH = keystore;
  env.REPORTED_ANDROID_KEYSTORE_ALIAS = env.REPORTED_ANDROID_UPLOAD_KEY_ALIAS;
  env.REPORTED_ANDROID_KEYSTORE_PASSWORD = env.REPORTED_ANDROID_UPLOAD_KEYSTORE_PASSWORD;
  env.REPORTED_ANDROID_KEY_PASSWORD = env.REPORTED_ANDROID_UPLOAD_KEY_PASSWORD || env.REPORTED_ANDROID_UPLOAD_KEYSTORE_PASSWORD;
  const args = process.argv.slice(2);
  const tasks = args.length ? args : [':androidApp:testDebugUnitTest',':shared:testAndroidHostTest',':androidApp:lintRelease',':androidApp:bundleRelease'];
  const props = readFileSync(resolve('native/gradle.properties'),'utf8');
  const versionName = props.match(/^reported\.versionName=(.+)$/m)?.[1]?.trim();
  const versionCode = props.match(/^reported\.versionCode=(\d+)$/m)?.[1];
  if (!versionName || !versionCode) throw new Error('Release version not found.');
  console.log(`Preparing cab.reported.nyc, version ${versionName} (${versionCode}), production Back4App default. No publishing.`);
  const result = spawnSync('cmd.exe',['/d','/s','/c','native\\gradlew.bat','-p','native',...tasks],{cwd:resolve('.'),env,stdio:'inherit'});
  if(result.error) throw result.error;
  process.exitCode = result.status ?? 1;
} finally {
  rmSync(signingDirectory,{recursive:true,force:true});
}
