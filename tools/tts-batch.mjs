#!/usr/bin/env node
// OFFLINE PLAN ONLY. This branch deliberately refuses ALL paid/cloud generation.
import {extractAudioManifest} from './audio-extract.mjs';
import {fileURLToPath} from 'node:url';

export const TTS_RATES_USD_PER_MILLION=Object.freeze({
  azure_neural_hd:22,google_chirp3_hd:30,eleven_multilingual_v2:80
});
export const TTS_RATE_SOURCE=Object.freeze({
  azure_neural_hd:'https://techcommunity.microsoft.com/blog/azure-ai-foundry-blog/azure-speech-%E2%80%93-neural-hd-text-to-speech-recent-voice-updates/4505380',
  google_chirp3_hd:'https://cloud.google.com/text-to-speech/pricing',
  eleven_multilingual_v2:'https://elevenlabs.io/pricing/api'
});
export function createTtsPlan({provider='azure_neural_hd',manifest=extractAudioManifest()}={}){
  if(!Object.hasOwn(TTS_RATES_USD_PER_MILLION,provider))throw new Error('RPM_TTS_PROVIDER_UNAPPROVED');
  if(manifest.releaseStatus!=='BLOCKED_NO_APPROVED_AUDIO' || !Array.isArray(manifest.items))
    throw new Error('RPM_TTS_MANIFEST_SCOPE_INVALID');
  const jobs=manifest.items.flatMap(item=>item.variants.map(v=>({
    sourceId:item.id,locale:'ro-RO',text:item.text,textSha256:item.textSha256,
    variant:v.variant,targetPath:v.path,
    provider,voiceId:'REQUIRES_VOICE_SELECTION_AND_LICENSE_REVIEW',
    rightsApproved:false,humanQaApproved:false,status:'PREPARE_ONLY'
  })));
  const totalCharacters=jobs.reduce((n,j)=>n+Array.from(j.text).length,0);
  return {mode:'DRY_RUN_NO_NETWORK_NO_BILLING',provider,renderCount:jobs.length,
    characters:totalCharacters,rateUsdPerMillion:TTS_RATES_USD_PER_MILLION[provider],
    listPriceEstimateUsd:Number((totalCharacters*TTS_RATES_USD_PER_MILLION[provider]/1e6).toFixed(6)),
    estimateExcludesMinimumsTaxesRegenerationsAndPlanCharges:true,jobs};
}
const invoked=process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1];
if(invoked){
  if(process.argv.includes('--execute')||process.argv.includes('--generate')||process.argv.includes('--upload')){
    console.error('RPM_TTS_PAID_EXECUTION_DISABLED_OWNER_APPROVAL_REQUIRED');
    process.exitCode=2;
  }else{
    const opt=process.argv.find(x=>x.startsWith('--provider='));
    const provider=opt?opt.split('=')[1]:'azure_neural_hd';
    console.log(JSON.stringify(createTtsPlan({provider}),null,2));
  }
}
