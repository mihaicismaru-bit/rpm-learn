import assert from 'node:assert/strict';
import {createHash,webcrypto} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {extractAudioManifest} from './audio-extract.mjs';
import {createTtsPlan,TTS_RATES_USD_PER_MILLION} from './tts-batch.mjs';
import {resolveOfflineAudio,RpmAudioGateError} from '../product/audio-library.mjs';
import {batchPlan,buildAzureSsml} from './tts-render-azure.mjs';

const manifest=extractAudioManifest();
assert.equal(manifest.sourceLessonId,'RLS07-P0-HELP-01');
assert.equal(manifest.items.length,3,'Every canonical audioText from the promoted lesson');
assert.deepEqual(manifest.items.map(x=>x.text),['Nu înțeleg.','Repetați, vă rog.','Mai încet, vă rog.']);
assert.equal(manifest.items.every(x=>x.variants.length===2&&x.variants.every(v=>v.status==='PENDING_HUMAN_QA')),true);
for(const provider of Object.keys(TTS_RATES_USD_PER_MILLION)){
  const plan=createTtsPlan({provider,manifest});
  assert.equal(plan.renderCount,6);
  assert.equal(plan.jobs.every(j=>j.status==='PREPARE_ONLY'&&j.humanQaApproved===false),true);
  assert.ok(plan.listPriceEstimateUsd>0);
}
assert.throws(()=>createTtsPlan({provider:'unsupported',manifest}),/PROVIDER_UNAPPROVED/);
const rejected=async options=>assert.rejects(()=>resolveOfflineAudio(options),e=>e instanceof RpmAudioGateError);
await rejected({manifest,itemId:manifest.items[0].id});
let paidCode=0;try{execFileSync(process.execPath,['tools/tts-batch.mjs','--execute'],{stdio:'pipe'});}catch(e){paidCode=e.status;}
assert.equal(paidCode,2,'Paid TTS execution must be impossible in candidate branch');
// Synthetic approved clip validates cache and digest; never a real generated voice.
const bytes=new TextEncoder().encode('TEST_SYNTHETIC_MEDIA_BYTES');
const checksum=createHash('sha256').update(bytes).digest('hex');
const accepted=structuredClone(manifest);
accepted.releaseStatus='APPROVED_HUMAN_QA';
accepted.items[0].acceptedBy='synthetic-test-teacher';
accepted.items[0].rightsApproved=true;
accepted.items[0].variants[0]={variant:'slow',path:'./media/synthetic-test.mp3',status:'APPROVED_HUMAN_QA',sha256:checksum};
const items=new Map();
const cache={match:async k=>items.get(k),put:async(k,v)=>items.set(k,v)};
const result=await resolveOfflineAudio({
  manifest:accepted,itemId:accepted.items[0].id,variant:'slow',
  cacheStorage:{open:async()=>cache},cryptoApi:webcrypto,
  fetchImpl:async()=>new Response(bytes,{status:200})
});
assert.equal(result.offlineReady,true);
assert.equal(items.size,1);
items.set(result.url,new Response(new TextEncoder().encode('TAMPERED'),{status:200}));
await rejected({manifest:accepted,itemId:accepted.items[0].id,variant:'slow',
  cacheStorage:{open:async()=>cache},cryptoApi:webcrypto,fetchImpl:async()=>{throw Error('offline');}});
const azureJobs=batchPlan(manifest);
assert.equal(azureJobs.length,6);
assert.ok(azureJobs.every(x=>x.ssml.includes('xml:lang="ro-RO"')&&x.voice.startsWith('ro-RO-')));
assert.ok(buildAzureSsml({text:'Nu înțeleg. & „repetați”',variant:'slow'}).includes('&amp;'));
assert.throws(()=>buildAzureSsml({text:'Hallo',variant:'normal',voice:'en-US-GuyNeural'}),/RPM_TTS_ROMANIAN_VOICE_REQUIRED/);
let blocked=0;try{execFileSync(process.execPath,['tools/tts-render-azure.mjs','--execute'],{stdio:'pipe'});}catch(e){blocked=e.status;}
assert.equal(blocked,2,'Azure billing path must require approval before making calls');
console.log('RPM_AUDIO_QA_PASS exact-fixture-extraction two-variants no-paid-generation approved-only sha256-offline-cache-tamper');
