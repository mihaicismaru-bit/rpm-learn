#!/usr/bin/env node
// Azure REST TTS candidate generator, explicitly gated. No accounts or calls by default.
import {extractAudioManifest} from './audio-extract.mjs';
import {createHash} from 'node:crypto';
import {mkdir,writeFile} from 'node:fs/promises';
import {fileURLToPath} from 'node:url';
import path from 'node:path';

const xml=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&apos;'}[c]));
const voicePattern=/^ro-RO-[A-Za-z0-9]+Neural$/;
export function buildAzureSsml({text,variant,voice='ro-RO-AlinaNeural'}){
  if(typeof text!=='string'||!text.trim()||text.length>3000)throw Error('RPM_TTS_SOURCE_TEXT_INVALID');
  if(!['slow','normal'].includes(variant))throw Error('RPM_TTS_VARIANT_INVALID');
  if(!voicePattern.test(voice))throw Error('RPM_TTS_ROMANIAN_VOICE_REQUIRED');
  const rate=variant==='slow'?'-20%':'0%';
  return '<speak version="1.0" xml:lang="ro-RO"><voice name="'+xml(voice)+'"><prosody rate="'+rate+'">'+xml(text)+'</prosody></voice></speak>';
}
export function batchPlan(manifest=extractAudioManifest(),voice='ro-RO-AlinaNeural'){
  if(manifest.releaseStatus!=='BLOCKED_NO_APPROVED_AUDIO')throw Error('RPM_TTS_SOURCE_RELEASE_GUARD');
  return manifest.items.flatMap(x=>x.variants.map(v=>({
    sourceId:x.id,sourceHash:x.textSha256,voice,
    variant:v.variant,targetPath:v.path,ssml:buildAzureSsml({text:x.text,variant:v.variant,voice})
  })));
}
function requireOwnerApprovedMode(){
  const env=process.env;
  if(!/^RPM-AUDIO-APPROVAL-[A-Z0-9-]{8,}$/.test(env.RPM_AUDIO_OWNER_APPROVAL_ID||'') ||
    env.RPM_AUDIO_RIGHTS_LICENSE_CONFIRMED!=='yes' ||
    env.RPM_AUDIO_PROVIDER_APPROVED!=='azure' ||
    !/^[0-9]+(?:\.[0-9]{1,2})?$/.test(env.RPM_AUDIO_BUDGET_CAP_USD||'') ||
    Number(env.RPM_AUDIO_BUDGET_CAP_USD)<0.01 ||
    !env.AZURE_SPEECH_KEY ||
    !/^[a-z0-9-]+$/.test(env.AZURE_SPEECH_REGION||'')){
    throw Error('RPM_TTS_PAID_EXECUTION_REQUIRES_OWNER_APPROVAL_RIGHTS_BUDGET_AND_CREDENTIALS');
  }
  const cap=Number(env.RPM_AUDIO_BUDGET_CAP_USD);
  const manifest=extractAudioManifest();
  const chars=manifest.items.reduce((n,x)=>n+x.variants.length*[...x.text].length,0);
  if(chars*22/1_000_000>cap)throw Error('RPM_TTS_ESTIMATED_COST_EXCEEDS_BUDGET');
  return {env,manifest};
}
async function execute(){
  const {env,manifest}=requireOwnerApprovedMode();
  const jobs=batchPlan(manifest,env.RPM_AUDIO_VOICE_ID||'ro-RO-AlinaNeural');
  const targetDir=new URL('../audio/generated/',import.meta.url);
  await mkdir(targetDir,{recursive:true});
  const generated=[];
  for(const item of jobs){
    const url='https://'+env.AZURE_SPEECH_REGION+'.tts.speech.microsoft.com/cognitiveservices/v1';
    const response=await fetch(url,{
      method:'POST',
      headers:{
        'Ocp-Apim-Subscription-Key':env.AZURE_SPEECH_KEY,
        'Content-Type':'application/ssml+xml',
        'X-Microsoft-OutputFormat':'audio-24khz-48kbitrate-mono-mp3'
      },
      body:item.ssml
    });
    if(!response.ok)throw Error('RPM_TTS_AZURE_REQUEST_FAILED_HTTP_'+response.status);
    const bytes=Buffer.from(await response.arrayBuffer());
    if(bytes.length<128)throw Error('RPM_TTS_EMPTY_OR_INVALID_MEDIA');
    const base=path.basename(item.targetPath);
    await writeFile(new URL(base,targetDir),bytes,{flag:'wx'});
    generated.push({sourceId:item.sourceId,variant:item.variant,voice:item.voice,
      filename:base,sha256:createHash('sha256').update(bytes).digest('hex'),
      status:'PENDING_HUMAN_QA',rightsApproved:false,acceptedBy:null});
  }
  await writeFile(new URL('render-results.pending-human-qa.json',targetDir),
    JSON.stringify({sourceLessonId:manifest.sourceLessonId,contentVersion:manifest.contentVersion,
      releaseStatus:'BLOCKED_NO_APPROVED_AUDIO',items:generated},null,2)+'\n',{flag:'wx'});
  console.log('RPM_TTS_CANDIDATES_ONLY_NOT_APPROVED',generated.length);
}
if(process.argv[1] && fileURLToPath(import.meta.url)===path.resolve(process.argv[1])){
  if(process.argv.includes('--execute')){
    execute().catch(e=>{console.error(e.message);process.exitCode=2;});
  }else if(process.argv.includes('--dry-run')){
    const jobs=batchPlan();
    console.log(JSON.stringify({mode:'NO_NETWORK_NO_BILLING',candidateRenders:jobs.length,
      voice:jobs[0]?.voice,targets:jobs.map(x=>({sourceId:x.sourceId,variant:x.variant,targetPath:x.targetPath}))},null,2));
  }else{
    console.error('Use --dry-run. --execute requires owner-approved budget, rights, credentials and environment.');
    process.exitCode=2;
  }
}
