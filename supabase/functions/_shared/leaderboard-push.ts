import { Claim, PushError, PushProvider, json, readBody, requirePushOperator } from './practice-push.ts';

export type LeaderboardClaim = Claim & {
  delivery_id:string; period:'week'|'all_time'; from_rank:number; to_rank:number;
};
export type LeaderboardBatch = {
  enabled:boolean; deliveries:LeaderboardClaim[]; observed?:number; seeded?:number;
  watching?:number; pending?:number; busy?:boolean;
};
export interface LeaderboardPushDatabase {
  claimLeaderboard(preview:boolean):Promise<LeaderboardBatch>;
  finishLeaderboard(id:string,status:'accepted'|'rejected'|'unknown',reason:string|null,invalidToken:string|null):Promise<void>;
}

export function leaderboardPayload(claim:LeaderboardClaim) {
  const week=claim.period==='week',from=claim.from_rank,to=claim.to_rank;
  const copy:Record<string,[string,string]>={
    en:['Your leaderboard position changed',`You moved from #${from} to #${to} ${week?'this week':'on the all-time leaderboard'}. Ready for another juggle?`],
    de:['Dein Rang hat sich geändert',`Du bist ${week?'diese Woche':'in der ewigen Bestenliste'} von Platz ${from} auf Platz ${to} gerutscht. Bereit für eine neue Runde?`],
    es:['Tu posición ha cambiado',`Has pasado del puesto ${from} al ${to} ${week?'esta semana':'en la clasificación histórica'}. ¿Listo para volver a jugar?`],
    fr:['Ta place a changé',`Tu es passé de la place ${from} à la place ${to} ${week?'cette semaine':'au classement général'}. Prêt à jongler à nouveau ?`],
    'pt-BR':['Sua posição mudou',`Você passou da posição ${from} para a ${to} ${week?'nesta semana':'no ranking geral'}. Que tal fazer mais embaixadinhas?`],
  };
  const [title,body]=copy[claim.locale??'en']??copy.en;
  return {aps:{alert:{title,body},sound:'default',category:'leaderboard-update','thread-id':'leaderboard'},
    juggle_route:'leaderboard',version:1};
}

/** Server-only polling; recipients, ranks and limits are selected atomically by SQL. */
export function leaderboardPushHandler(db:LeaderboardPushDatabase,provider:PushProvider,operatorSecret:string) {
  return async(req:Request):Promise<Response>=>{
    if(req.method!=='POST') return json({error:'method_not_allowed'},405);
    try {
      await requirePushOperator(req,operatorSecret);
      const input=await readBody(req);
      if(Object.keys(input).some(k=>k!=='send') || typeof input.send!=='boolean') throw new PushError(400,'invalid_request');
      const batch=await db.claimLeaderboard(!input.send);
      if(!input.send) return json({enabled:batch.enabled,preview:true,watching:batch.watching??0,pending:batch.pending??0});
      const counts={accepted:0,rejected:0,unknown:0};
      let cursor=0;
      await Promise.all(Array.from({length:Math.min(10,batch.deliveries.length)},async()=>{
        while(cursor<batch.deliveries.length) {
          const claim=batch.deliveries[cursor++];
          // A reserved delivery is never automatically retried after a timeout.
          try {
            const result=await provider.send(claim,claim.delivery_id,leaderboardPayload(claim));
            const status=result.accepted?'accepted':'rejected';
            await db.finishLeaderboard(claim.delivery_id,status,result.reason??null,result.invalidToken?claim.token!:null);
            counts[status]++;
          } catch(error) {
            const missing=error instanceof PushError && error.code==='provider_not_configured';
            const status=missing?'rejected':'unknown';
            await db.finishLeaderboard(claim.delivery_id,status,missing?'provider_not_configured':'provider_outcome_unknown',null);
            counts[status]++;
          }
        }
      }));
      return json({enabled:batch.enabled,busy:batch.busy??false,observed:batch.observed??0,seeded:batch.seeded??0,
        claimed:batch.deliveries.length,...counts});
    } catch(error) {
      return error instanceof PushError?json({error:error.code},error.status):json({error:'push_unavailable'},503);
    }
  };
}
