-- Server-side rank alerts. Deployment starts disabled; the first enabled poll
-- seeds current standings without notifying anybody about historical changes.
begin;

create table private.leaderboard_push_config (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false
);
insert into private.leaderboard_push_config(singleton) values(true);

create table private.leaderboard_push_state (
  user_id uuid not null references public.profiles(id) on delete cascade,
  period text not null check(period in ('week','all_time')),
  period_start timestamptz not null,
  rank bigint not null check(rank>0),
  touches integer not null,
  achieved_at timestamptz not null,
  pending_from_rank bigint,
  pending_at timestamptz,
  updated_at timestamptz not null,
  primary key(user_id,period),
  check((pending_from_rank is null)=(pending_at is null))
);

create table private.leaderboard_push_deliveries (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  installation_id uuid references private.push_installations(id) on delete set null,
  period text not null check(period in ('week','all_time')),
  from_rank bigint not null,
  to_rank bigint not null check(to_rank>from_rank),
  status text not null default 'pending' check(status in ('pending','accepted','rejected','unknown')),
  reason text,
  created_at timestamptz not null default now(),
  finished_at timestamptz
);
create index leaderboard_push_user_recent on private.leaderboard_push_deliveries(user_id,created_at desc);
alter table private.leaderboard_push_config enable row level security;
alter table private.leaderboard_push_state enable row level security;
alter table private.leaderboard_push_deliveries enable row level security;
revoke all on private.leaderboard_push_config,private.leaderboard_push_state,private.leaderboard_push_deliveries from public,anon,authenticated;
grant all on private.leaderboard_push_config,private.leaderboard_push_state,private.leaderboard_push_deliveries to service_role;

create function private.reset_leaderboard_push_activation() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if old.enabled is distinct from new.enabled then delete from private.leaderboard_push_state; end if;
  return null;
end;
$$;
revoke all on function private.reset_leaderboard_push_activation() from public,anon,authenticated;
create trigger leaderboard_push_activation_changed after update on private.leaderboard_push_config
  for each row execute function private.reset_leaderboard_push_activation();

-- Identical global ranking eligibility and tie breaks to reviewed_juggling_leaderboard.
create function private.leaderboard_push_standings(p_now timestamptz)
returns table(user_id uuid,period text,period_start timestamptz,rank bigint,touches integer,achieved_at timestamptz)
language sql stable security definer set search_path='' as $$
  with periods(period,period_start) as (
    values ('week',date_trunc('week',p_now at time zone 'UTC') at time zone 'UTC'),
      ('all_time',timestamptz '2020-01-01 00:00:00+00')
  ), best as (
    select distinct on(t.period,s.user_id) t.period,t.period_start,s.user_id,
      s.streak_touches as touches,s.completed_at
    from periods t join public.juggling_sessions s on s.completed_at>=t.period_start and s.completed_at<=p_now
    join public.profiles p on p.id=s.user_id
    where s.source='recording' and s.score_status<>'rejected' and s.streak_touches>0
      and p.leaderboard_visible and p.deletion_requested_at is null
    order by t.period,s.user_id,s.streak_touches desc,s.completed_at,s.id
  )
  select b.user_id,b.period,b.period_start,
    row_number() over(partition by b.period order by b.touches desc,b.completed_at,b.user_id),b.touches,b.completed_at
  from best b;
$$;
revoke all on function private.leaderboard_push_standings(timestamptz) from public,anon,authenticated;
grant execute on function private.leaderboard_push_standings(timestamptz) to service_role;

-- Drop queued state on opt-out, sign-out/account change or capability removal,
-- even if the user re-enables between scheduled polls. No historical catch-up.
create function private.reset_leaderboard_push_enrollment() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if tg_op='DELETE' then
    delete from private.leaderboard_push_state where user_id=old.user_id;
  elsif (old.user_id,old.leaderboard_enabled,old.notification_routes_version)
    is distinct from (new.user_id,new.leaderboard_enabled,new.notification_routes_version) then
    delete from private.leaderboard_push_state where user_id=old.user_id or user_id=new.user_id;
  end if;
  return null;
end;
$$;
revoke all on function private.reset_leaderboard_push_enrollment() from public,anon,authenticated;
create trigger leaderboard_push_enrollment_changed after update or delete on private.push_installations
  for each row execute function private.reset_leaderboard_push_enrollment();

create function public.claim_leaderboard_pushes(p_preview boolean default true,p_now timestamptz default now())
returns jsonb language plpgsql security definer set search_path='' as $$
declare r record; old_state private.leaderboard_push_state; d record; delivery uuid;
  from_rank bigint; pending_time timestamptz; deliveries jsonb:='[]'::jsonb;
  is_enabled boolean; seeded integer:=0; observed integer:=0;
begin
  if p_preview is null or p_now is null then raise exception 'Invalid request' using errcode='22023'; end if;
  select enabled into is_enabled from private.leaderboard_push_config where singleton;
  is_enabled:=coalesce(is_enabled,false);
  -- Preview is strictly read-only and never exposes device tokens.
  if p_preview then
    return jsonb_build_object('enabled',is_enabled,'preview',true,'deliveries','[]'::jsonb,
      'watching',(select count(*) from private.leaderboard_push_state),
      'pending',(select count(*) from private.leaderboard_push_state where pending_at is not null));
  end if;
  if not pg_try_advisory_xact_lock(hashtextextended('juggledude-leaderboard-push',0)) then
    return jsonb_build_object('enabled',is_enabled,'busy',true,'deliveries','[]'::jsonb);
  end if;
  if not is_enabled then
    delete from private.leaderboard_push_state;
    return jsonb_build_object('enabled',false,'deliveries','[]'::jsonb);
  end if;
  -- Refresh all eligible standings in one snapshot; new users and a new UTC
  -- week are baselines. A removed/rejected own best score is not an overtake.
  for r in select s.* from private.leaderboard_push_standings(p_now) s
    where exists(select 1 from private.push_installations i where i.user_id=s.user_id
      and i.leaderboard_enabled and i.notification_routes_version>=1 and i.token is not null
      and i.environment='production' and i.bundle_id='com.juggledude' and i.updated_at>p_now-interval '90 days')
  loop
    observed:=observed+1;
    select * into old_state from private.leaderboard_push_state where user_id=r.user_id and period=r.period;
    from_rank:=null; pending_time:=null;
    if found and old_state.period_start=r.period_start
      and (r.touches>old_state.touches or (r.touches=old_state.touches and r.achieved_at<=old_state.achieved_at)) then
      if old_state.pending_at>p_now-interval '24 hours' and r.rank>old_state.pending_from_rank then
        from_rank:=old_state.pending_from_rank; pending_time:=old_state.pending_at;
      elsif r.rank>old_state.rank then
        from_rank:=old_state.rank; pending_time:=p_now;
      end if;
    elsif not found or old_state.period_start<>r.period_start then
      seeded:=seeded+1;
    end if;
    insert into private.leaderboard_push_state as s values
      (r.user_id,r.period,r.period_start,r.rank,r.touches,r.achieved_at,from_rank,pending_time,p_now)
    on conflict(user_id,period) do update set period_start=excluded.period_start,rank=excluded.rank,
      touches=excluded.touches,achieved_at=excluded.achieved_at,pending_from_rank=excluded.pending_from_rank,
      pending_at=excluded.pending_at,updated_at=excluded.updated_at;
  end loop;
  delete from private.leaderboard_push_state where updated_at<>p_now;
  -- One freshest production device per account, one alert across both boards
  -- per 24 hours (including ambiguous outcomes). Prefer this week's board.
  for d in
    select distinct on(s.user_id) s.*,i.id as installation_id,i.token,i.bundle_id,i.environment,i.locale
    from private.leaderboard_push_state s
    join lateral (
      select i.* from private.push_installations i where i.user_id=s.user_id
        and i.leaderboard_enabled and i.notification_routes_version>=1 and i.token is not null
        and i.environment='production' and i.bundle_id='com.juggledude' and i.updated_at>p_now-interval '90 days'
      order by i.updated_at desc,i.id limit 1
    ) i on true
    where s.pending_at is not null
      and extract(hour from p_now at time zone i.time_zone)>=9
      and extract(hour from p_now at time zone i.time_zone)<21
      and not exists(select 1 from private.leaderboard_push_deliveries x
        where x.user_id=s.user_id and x.created_at>p_now-interval '24 hours')
      and not exists(select 1 from private.push_deliveries x join private.push_installations xi on xi.id=x.installation_id
        where xi.user_id=s.user_id and x.status in ('pending','accepted','unknown')
          and x.created_at>p_now-interval '2 hours')
    order by s.user_id,(s.period='week') desc limit 50
  loop
    -- Lock the installation through the claim to serialize account/opt-in changes.
    perform 1 from private.push_installations where id=d.installation_id and user_id=d.user_id
      and leaderboard_enabled and token=d.token for update;
    if not found then continue; end if;
    insert into private.leaderboard_push_deliveries(user_id,installation_id,period,from_rank,to_rank,created_at)
      values(d.user_id,d.installation_id,d.period,d.pending_from_rank,d.rank,p_now) returning id into delivery;
    deliveries:=deliveries || jsonb_build_array(jsonb_build_object('eligible',true,'delivery_id',delivery,
      'token',d.token,'bundle_id',d.bundle_id,'environment',d.environment,'locale',d.locale,
      'period',d.period,'from_rank',d.pending_from_rank,'to_rank',d.rank));
    -- Clear both board events so the other board cannot become a duplicate tomorrow.
    update private.leaderboard_push_state set pending_at=null,pending_from_rank=null where user_id=d.user_id;
  end loop;
  delete from private.leaderboard_push_deliveries where created_at<p_now-interval '30 days';
  return jsonb_build_object('enabled',true,'observed',observed,'seeded',seeded,'deliveries',deliveries);
end;
$$;
revoke all on function public.claim_leaderboard_pushes(boolean,timestamptz) from public,anon,authenticated;
grant execute on function public.claim_leaderboard_pushes(boolean,timestamptz) to service_role;

create function public.finish_leaderboard_push(p_delivery_id uuid,p_status text,p_reason text,p_invalid_token text default null)
returns void language plpgsql security definer set search_path='' as $$
declare installation uuid;
begin
  if p_status not in ('accepted','rejected','unknown') or p_status is null then
    raise exception 'Invalid status' using errcode='22023'; end if;
  update private.leaderboard_push_deliveries set status=p_status,reason=left(p_reason,80),finished_at=now()
    where id=p_delivery_id and status='pending' returning installation_id into installation;
  if installation is not null and p_invalid_token is not null and p_status='rejected' then
    update private.push_installations set token=null,training_enabled=false,leaderboard_enabled=false,next_practice_at=null
      where id=installation and token=p_invalid_token;
  end if;
end;
$$;
revoke all on function public.finish_leaderboard_push(uuid,text,text,text) from public,anon,authenticated;
grant execute on function public.finish_leaderboard_push(uuid,text,text,text) to service_role;
notify pgrst,'reload schema';
commit;
