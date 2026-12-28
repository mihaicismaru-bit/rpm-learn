#!/usr/bin/env node
// RPM LEARN — extracts EVERY explicit audioText field from promoted adult lesson fixture.
// This is NOT a complete extraction of AM22N unpublished adult manuscripts.
import {lesson} from '../canonical/s2b/v2.6/fixture.mjs';
import {createHash} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import fs from 'node:fs';

const sha=text=>createHash('sha256').update(text.normalize('NFC'),'utf8').digest('hex');
export function extractAudioManifest(current=lesson){
  if(!['RLS-07','RLS-08','RLS-09'].includes(current?.source?.lane) ||
     current?.source?.audience!=='16+' || !Array.isArray(current.items)) {
    throw new Error('RPM_AUDIO_ADULT_SOURCE_GATE_REQUIRED');
  }
  const lines=[];
  const observedIds=new Set();
  for(const item of current.items){
    if(item.audioText===undefined)continue;
    if(typeof item.audioText!=='string' || !item.audioText.trim() || !item.id || observedIds.has(item.id)){
      throw new Error('RPM_AUDIO_SOURCE_ITEM_INVALID');
    }
    observedIds.add(item.id);
    const text=item.audioText.normalize('NFC');
    const digest=sha(text);
    lines.push({
      id:current.lessonId+':'+item.id,
      lessonId:current.lessonId,
      itemId:item.id,
      sourceLane:current.source.lane,
      audience:current.source.audience,
      contentVersion:current.contentVersion,
      text,
      textSha256:digest,
      sourceArtifactIds:[...current.source.artifactIds],
      sourceObserved:current.source.sourceObserved,
      variants:[
        {variant:'slow',path:'./media/'+digest.slice(0,20)+'-slow.mp3',status:'PENDING_HUMAN_QA',sha256:null},
        {variant:'normal',path:'./media/'+digest.slice(0,20)+'-normal.mp3',status:'PENDING_HUMAN_QA',sha256:null}
      ],
      acceptedBy:null,
      rightsApproved:false
    });
  }
  return {schemaVersion:1,scope:'CURRENT_PROMOTED_PRODUCT_ONLY',releaseStatus:'BLOCKED_NO_APPROVED_AUDIO',
   generatedFrom:'canonical/s2b/v2.6/fixture.mjs',sourceLessonId:current.lessonId,
   contentVersion:current.contentVersion,items:lines};
}
const invoked=process.argv[1] && fileURLToPath(import.meta.url)===process.argv[1];
if(invoked){
  const manifest=extractAudioManifest();
  if(process.argv.includes('--write')){
    const filename=new URL('../audio/rls07-p0-audio-manifest.candidate.json',import.meta.url);
    fs.mkdirSync(new URL('../audio/',import.meta.url),{recursive:true});
    fs.writeFileSync(filename,JSON.stringify(manifest,null,2)+'\n');
    console.log('RPM_AUDIO_MANIFEST_WRITTEN_PEND_QA',manifest.items.length);
  }else{
    console.log(JSON.stringify({status:'DRY_RUN',lessonId:manifest.sourceLessonId,
     explicitAudioItems:manifest.items.length,distinctTexts:new Set(manifest.items.map(x=>x.text)).size,
     candidateRenders:manifest.items.length*2,items:manifest.items.map(x=>({itemId:x.itemId,text:x.text}))},null,2));
  }
}
