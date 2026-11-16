import { assert, assertEquals } from 'jsr:@std/assert@1';
import { LeaderboardBatch, LeaderboardPushDatabase, leaderboardPayload, leaderboardPushHandler } from './leaderboard-push.ts';
import { ApplePushProvider, SupabasePushDatabase } from './practice-push-runtime.ts';
import { PushProvider, PushError } from './practice-push.ts';
const secret='a'.repeat(64),token='b'.repeat(64),id='20000000-0000-4000-8000-000000000001';
const request=(body:unknown,bearer=secret)=>new Request('https://example.test',{
  method:'POST',headers:{Authorization:`Bearer ${bearer}`},body:JSON.stringify(body)});
class Database implements LeaderboardPushDatabase {
  previews:boolean[]=[]; finishes:unknown[][]=[];
  batch:LeaderboardBatch={enabled:true,watching:2,pending:1,deliveries:[{eligible:true,delivery_id:id,token,
    bundle_id:'com.juggledude',environment:'production',locale:'en',period:'week',from_rank:3,to_rank:4}]};
  async claimLeaderboard(preview:boolean){this.previews.push(preview);return this.batch;}
  async finishLeaderboard(...args:Parameters<LeaderboardPushDatabase['finishLeaderboard']>){this.finishes.push(args);}
}
class Provider implements PushProvider {
  calls:unknown[]=[]; fail:Error|undefined; result={accepted:true,invalidToken:false};
  async send(_claim:unknown,_id:string,payload:unknown){this.calls.push(payload);if(this.fail)throw this.fail;return this.result;}
}
Deno.test('rank sender rejects missing operator auth, recipients, ranks and implicit send',async()=>{
  const db=new Database(),provider=new Provider(),handle=leaderboardPushHandler(db,provider,secret);
  assertEquals((await handle(request({send:true},'wrong'))).status,401);
  for(const body of [{},{send:'true'},{send:true,user_id:id},{send:true,from_rank:1}])
    assertEquals((await handle(request(body))).status,400);
  assertEquals(db.previews.length,0);assertEquals(provider.calls.length,0);
});
Deno.test('preview exposes only aggregate counts, with no provider call or reservation',async()=>{
  const db=new Database(),provider=new Provider(),handle=leaderboardPushHandler(db,provider,secret);
  const result=await(await handle(request({send:false}))).json();
  assertEquals(result,{enabled:true,preview:true,watching:2,pending:1});
  assert(!JSON.stringify(result).includes(token));assertEquals(db.previews,[true]);assertEquals(provider.calls.length,0);
});
Deno.test('accepted, invalid-token and uncertain outcomes are recorded without retry',async()=>{
  const db=new Database(),provider=new Provider(),handle=leaderboardPushHandler(db,provider,secret);
  const send=async()=>await(await handle(request({send:true}))).json();
  assertEquals((await send()).accepted,1);
  assertEquals((provider.calls[0] as {aps:{category:string}}).aps.category,'leaderboard-update');
  provider.result={accepted:false,invalidToken:true};assertEquals((await send()).rejected,1);
  assertEquals(db.finishes[1][3],token);
  provider.fail=new Error('timeout');assertEquals((await send()).unknown,1);assertEquals(provider.calls.length,3);
  assertEquals(db.finishes[2][1],'unknown');
  provider.fail=new PushError(503,'provider_not_configured');assertEquals((await send()).rejected,1);
  db.batch={enabled:false,deliveries:[]};assertEquals((await send()).claimed,0);assertEquals(provider.calls.length,4);
});
Deno.test('all supported locales use the existing leaderboard route for both boards',()=>{
  const claim=new Database().batch.deliveries[0];
  for(const locale of ['en','de','es','fr','pt-BR']) for(const period of ['week','all_time'] as const) {
    const p=leaderboardPayload({...claim,locale,period});
    assert(p.aps.alert.body.includes('3'));assert(p.aps.alert.body.includes('4'));
    assertEquals(p.aps.category,'leaderboard-update');assertEquals(p.juggle_route,'leaderboard');
    assert(new TextEncoder().encode(JSON.stringify(p)).length<4096);
  }
});
Deno.test('runtime uses service RPCs without accepting client-selected time or targets',async()=>{
  const calls:{url:string;body:unknown}[]=[];
  const db=new SupabasePushDatabase('https://example.test','server-key',async(url,init)=>{
    calls.push({url:String(url),body:JSON.parse(String(init?.body))});
    return Response.json({enabled:true,deliveries:[]});
  });
  await db.claimLeaderboard(true);await db.finishLeaderboard(id,'unknown','provider_outcome_unknown',null);
  assert(calls[0].url.endsWith('/claim_leaderboard_pushes'));assertEquals(calls[0].body,{p_preview:true});
  assert(calls[1].url.endsWith('/finish_leaderboard_push'));
});
Deno.test('leaderboard APNs collapse identifier cannot replace a practice reminder',async()=>{
  const pair=await crypto.subtle.generateKey({name:'ECDSA',namedCurve:'P-256'},true,['sign','verify']);
  const raw=new Uint8Array(await crypto.subtle.exportKey('pkcs8',pair.privateKey));
  const key={teamID:'G276PSQ2LH',keyID:'TESTKEY123',privateKey:`-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...raw))}\n-----END PRIVATE KEY-----`};
  const collapse:string[]=[];
  const fetcher:typeof fetch=async(_url,init)=>{collapse.push(new Headers(init?.headers).get('apns-collapse-id')!);return new Response(null,{status:200});};
  const claim=new Database().batch.deliveries[0];
  const practice=new ApplePushProvider({production:key},fetcher);
  const leaderboard=new ApplePushProvider({production:key},fetcher,()=>Date.now(),5000,'leaderboard-update');
  await practice.send(claim,id,{});await leaderboard.send(claim,id,leaderboardPayload(claim));
  assertEquals(collapse,['training-invite','leaderboard-update']);practice.close();leaderboard.close();
});
