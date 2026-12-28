// Prepared PWA media gate. Cannot play or cache candidate/unreviewed recordings.
export class RpmAudioGateError extends Error{
  constructor(code){super(code);this.code=code;this.name='RpmAudioGateError';}
}
const deny=code=>{throw new RpmAudioGateError(code);};
function approvedItem(manifest,itemId,variant){
  if(!manifest || manifest.releaseStatus!=='APPROVED_HUMAN_QA' ||
    !['slow','normal'].includes(variant) || !Array.isArray(manifest.items))deny('RPM_AUDIO_RELEASE_NOT_APPROVED');
  const item=manifest.items.find(x=>x.id===itemId);
  const clip=item?.variants?.find(x=>x.variant===variant);
  if(!item || !item.rightsApproved || !item.acceptedBy ||
     !clip || clip.status!=='APPROVED_HUMAN_QA' ||
     !/^[0-9a-f]{64}$/.test(clip.sha256??'') ||
     !/^\.\/media\/[a-zA-Z0-9._-]+\.mp3$/.test(clip.path||''))
     deny('RPM_AUDIO_ASSET_NOT_APPROVED');
  return clip;
}
function hex(bytes){return Array.from(new Uint8Array(bytes),x=>x.toString(16).padStart(2,'0')).join('');}
export async function resolveOfflineAudio({manifest,itemId,variant='normal',fetchImpl=globalThis.fetch,
  cacheStorage=globalThis.caches,cryptoApi=globalThis.crypto,baseUrl=import.meta.url}){
  const clip=approvedItem(manifest,itemId,variant);
  if(!cacheStorage?.open || !cryptoApi?.subtle?.digest || typeof fetchImpl!=='function')
    deny('RPM_AUDIO_SECURE_OFFLINE_RUNTIME_UNAVAILABLE');
  const url=new URL(clip.path,baseUrl);
  if(!url.pathname.endsWith('.mp3'))deny('RPM_AUDIO_URL_INVALID');
  const cache=await cacheStorage.open('rpm-approved-audio-v1');
  let response=await cache.match(url.href);
  if(!response){
    response=await fetchImpl(url.href,{cache:'no-store'});
    if(!response?.ok)deny('RPM_AUDIO_FETCH_FAILED');
  }
  const body=await response.arrayBuffer();
  const actual=hex(await cryptoApi.subtle.digest('SHA-256',body));
  if(actual!==clip.sha256)deny('RPM_AUDIO_CONTENT_SHA_MISMATCH');
  await cache.put(url.href,new Response(body,{status:200,headers:{'Content-Type':'audio/mpeg'}}));
  return {url:url.href,bytes:body.byteLength,source:'QA_LOCKED_VERIFIED',offlineReady:true};
}
