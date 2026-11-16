begin;
create function pg_temp.score(u uuid,n integer,t timestamptz,src text default 'recording',status text default 'device_reported')
returns uuid language plpgsql as $$
declare s uuid:=gen_random_uuid();
begin
  insert into public.juggling_sessions(id,user_id,touch_count,duration_ms,source,completed_at,app_version,counter_version,
    streak_touches,streak_start_ms,streak_end_ms,score_status)
    values(s,u,n,greatest(60000,n*1000),src,t,'test','test',n,0,greatest(60000,n*1000),status);
  return s;
end;
$$;
savepoint first_scenarios;
do $$
declare u uuid:=gen_random_uuid(); rival uuid:=gen_random_uuid(); other uuid:=gen_random_uuid();
  i uuid:=gen_random_uuid(); second_phone uuid:=gen_random_uuid(); guest uuid:=gen_random_uuid();
  t timestamptz:='2026-11-16 12:00:00+00';
  b jsonb; d uuid; s uuid; board text; published jsonb; expected jsonb;
begin
  assert not has_function_privilege('anon','public.claim_leaderboard_pushes(boolean,timestamptz)','EXECUTE');
  assert not has_function_privilege('authenticated','public.finish_leaderboard_push(uuid,text,text,text)','EXECUTE');
  assert has_function_privilege('service_role','public.claim_leaderboard_pushes(boolean,timestamptz)','EXECUTE');
  assert not has_table_privilege('authenticated','private.leaderboard_push_state','SELECT');
  insert into auth.users(id) values(u),(rival),(other);
  update public.profiles set leaderboard_visible=true where id in(u,rival,other);
  perform pg_temp.score(u,100,t-interval '1 hour');
  perform pg_temp.score(rival,90,t-interval '2 hours');
  perform pg_temp.score(other,100,t-interval '30 minutes'); -- tie loses to earlier score
  perform pg_temp.score(other,999,t,'gallery');
  perform pg_temp.score(other,999,t,'recording','rejected');
  perform public.sync_notification_installation(i,repeat('a',64),1,'com.juggledude','production',repeat('b',64),false,true,1,'en',u,1080,'UTC');
  perform public.sync_notification_installation(second_phone,repeat('c',64),1,'com.juggledude','production',repeat('d',64),false,true,1,'de',u,1080,'UTC');
  perform public.sync_notification_installation(guest,repeat('e',64),1,'com.juggledude','production',repeat('f',64),false,true,1,'en',null,1080,'UTC');
  -- Ranking parity with the public app RPC, including ties and excluded scores.
  foreach board in array array['week','all_time'] loop
    published:=public.reviewed_juggling_leaderboard(board,null,100)->'entries';
    select coalesce(jsonb_agg(jsonb_build_object('user_id',x.user_id,'rank',x.rank,'touches',x.touches) order by x.rank),'[]')
      into expected from private.leaderboard_push_standings(now()) x where x.period=board;
    select coalesce(jsonb_agg(jsonb_build_object('user_id',x->'user_id','rank',x->'rank','touches',x->'touches') order by (x->>'rank')::int),'[]')
      into published from jsonb_array_elements(published) x;
    assert published=expected,'rank ordering differs from public leaderboard';
  end loop;
  b:=public.claim_leaderboard_pushes(false,t); assert not (b->>'enabled')::boolean;
  update private.leaderboard_push_config set enabled=true;
  b:=public.claim_leaderboard_pushes(true,t); assert (b->>'watching')::int=0;
  assert not exists(select 1 from private.leaderboard_push_state);
  b:=public.claim_leaderboard_pushes(false,t);
  assert jsonb_array_length(b->'deliveries')=0 and (b->>'seeded')::int=2,'activation must only seed';
  assert (select count(*)=2 from private.leaderboard_push_state),'one account, two boards, no guest';
  -- Overnight overtake waits; first morning sends one weekly alert to one phone.
  perform pg_temp.score(rival,110,t+interval '9 hours');
  b:=public.claim_leaderboard_pushes(false,t+interval '10 hours');
  assert jsonb_array_length(b->'deliveries')=0;
  assert (select count(*)=2 from private.leaderboard_push_state where pending_from_rank=1);
  b:=public.claim_leaderboard_pushes(false,t+interval '21 hours');
  assert jsonb_array_length(b->'deliveries')=1;
  assert b->'deliveries'->0->>'period'='week';
  assert (b->'deliveries'->0->>'from_rank')::int=1 and (b->'deliveries'->0->>'to_rank')::int=2;
  d:=(b->'deliveries'->0->>'delivery_id')::uuid;
  -- Ambiguous delivery is not retried; another fall respects the account-wide cap.
  perform public.finish_leaderboard_push(d,'unknown','provider_outcome_unknown',null);
  perform pg_temp.score(other,120,t+interval '21 hours');
  b:=public.claim_leaderboard_pushes(false,t+interval '22 hours');
  assert jsonb_array_length(b->'deliveries')=0;
  b:=public.claim_leaderboard_pushes(false,t+interval '22 hours 5 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  assert (select count(*)=1 from private.leaderboard_push_deliveries);
  -- Recovery clears a waiting event, and deleting an own best is not an overtake.
  s:=pg_temp.score(u,130,t+interval '22 hours 10 minutes');
  perform public.claim_leaderboard_pushes(false,t+interval '22 hours 15 minutes');
  assert not exists(select 1 from private.leaderboard_push_state where pending_at is not null);
  delete from public.juggling_sessions where user_id=u and id=s;
  perform public.claim_leaderboard_pushes(false,t+interval '22 hours 20 minutes');
  assert not exists(select 1 from private.leaderboard_push_state where pending_at is not null);
  -- Pause/resume and sign-out/opt-out drop old state immediately.
  update private.leaderboard_push_config set enabled=false;
  assert not exists(select 1 from private.leaderboard_push_state);
  update private.leaderboard_push_config set enabled=true;
  b:=public.claim_leaderboard_pushes(false,t+interval '22 hours 25 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  update private.push_installations set leaderboard_enabled=false where id in(i,second_phone);
  assert not exists(select 1 from private.leaderboard_push_state);
  update private.push_installations set leaderboard_enabled=true where id=i;
  b:=public.claim_leaderboard_pushes(false,t+interval '22 hours 30 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  -- Invalid old token cannot disable refreshed registration; current invalid token does.
  insert into private.leaderboard_push_deliveries(user_id,installation_id,period,from_rank,to_rank)
    values(u,i,'all_time',1,2) returning id into d;
  update private.push_installations set token=repeat('1',64) where id=i;
  perform public.finish_leaderboard_push(d,'rejected','BadDeviceToken',repeat('b',64));
  assert (select leaderboard_enabled from private.push_installations where id=i);
  insert into private.leaderboard_push_deliveries(user_id,installation_id,period,from_rank,to_rank)
    values(u,i,'all_time',1,2) returning id into d;
  perform public.finish_leaderboard_push(d,'rejected','BadDeviceToken',repeat('1',64));
  assert (select token is null and not leaderboard_enabled from private.push_installations where id=i);
  assert not exists(select 1 from private.leaderboard_push_state);
  -- A new UTC week has no previous-week rank to lose.
  update private.push_installations set token=repeat('1',64),leaderboard_enabled=true where id=i;
  perform public.claim_leaderboard_pushes(false,t+interval '22 hours 35 minutes');
  t:=(date_trunc('week',t at time zone 'UTC') at time zone 'UTC')+interval '7 days 12 hours';
  perform pg_temp.score(u,80,t-interval '1 hour');
  perform pg_temp.score(rival,150,t-interval '2 hours');
  -- Only test weekly reset; all-time may correctly see a new overtake.
  perform public.claim_leaderboard_pushes(false,t);
  assert (select rank=2 and pending_at is null from private.leaderboard_push_state where user_id=u and period='week');
end;
$$;
rollback to first_scenarios;
do $$
declare u uuid:=gen_random_uuid(); rival uuid:=gen_random_uuid(); i uuid:=gen_random_uuid();
  t timestamptz:='2026-11-16 12:00:00+00'; b jsonb; practice uuid:=gen_random_uuid();
begin
  insert into auth.users(id) values(u),(rival);
  update public.profiles set leaderboard_visible=true where id in(u,rival);
  -- Scores only on all-time prove that weekly membership isn't required.
  perform pg_temp.score(u,100,t-interval '2 days');
  perform pg_temp.score(rival,90,t-interval '2 days');
  perform public.sync_notification_installation(i,repeat('a',64),1,'com.juggledude','production',repeat('b',64),true,true,1,'en',u,1080,'UTC');
  update private.leaderboard_push_config set enabled=true;
  perform public.claim_leaderboard_pushes(false,t);
  perform pg_temp.score(rival,110,t-interval '1 day');
  -- A recent practice alert defers a valid leaderboard event for two hours.
  insert into private.push_deliveries(id,installation_id,kind,status,created_at)
    values(practice,i,'practice_invite','accepted',t);
  b:=public.claim_leaderboard_pushes(false,t+interval '5 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  b:=public.claim_leaderboard_pushes(false,t+interval '2 hours 5 minutes');
  assert jsonb_array_length(b->'deliveries')=1 and b->'deliveries'->0->>'period'='all_time';
  -- Hidden/deleting users stop being watched, without preserving stale alerts.
  update public.profiles set leaderboard_visible=false where id=u;
  perform public.claim_leaderboard_pushes(false,t+interval '2 hours 10 minutes');
  assert not exists(select 1 from private.leaderboard_push_state where user_id=u);
  update public.profiles set leaderboard_visible=true where id=u;
  b:=public.claim_leaderboard_pushes(false,t+interval '2 hours 15 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  -- An event blocked by the daily cap expires, rather than sending days later.
  perform pg_temp.score(u,120,t+interval '3 hours');
  perform public.claim_leaderboard_pushes(false,t+interval '3 hours 5 minutes');
  perform pg_temp.score(rival,130,t+interval '4 hours');
  b:=public.claim_leaderboard_pushes(false,t+interval '4 hours 5 minutes');
  assert jsonb_array_length(b->'deliveries')=0;
  assert exists(select 1 from private.leaderboard_push_state where user_id=u and pending_at is not null);
  b:=public.claim_leaderboard_pushes(false,t+interval '2 days');
  assert jsonb_array_length(b->'deliveries')=0;
  assert not exists(select 1 from private.leaderboard_push_state where user_id=u and pending_at is not null);
  -- Sign-out resets state even when the preference stays on.
  update private.push_installations set user_id=null where id=i;
  assert not exists(select 1 from private.leaderboard_push_state where user_id=u);
  update private.push_installations set user_id=u where id=i;
  perform public.claim_leaderboard_pushes(false,t+interval '2 days 5 minutes');
  update public.profiles set deletion_requested_at=now() where id=u;
  perform public.claim_leaderboard_pushes(false,t+interval '2 days 10 minutes');
  assert not exists(select 1 from private.leaderboard_push_state where user_id=u);
  delete from public.profiles where id=u;
  assert not exists(select 1 from private.leaderboard_push_deliveries where user_id=u);
end;
$$;
rollback;
