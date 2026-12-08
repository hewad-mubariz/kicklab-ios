-- Apply the rank-alert migration and deploy send-leaderboard-push first.
-- Uses the existing server sender secret from Vault; never copy it into code.
do $$ begin
  if not exists(select 1 from vault.decrypted_secrets where name='juggledude_project_url')
    or not exists(select 1 from vault.decrypted_secrets where name='juggledude_practice_sender_secret') then
    raise exception 'Configure sender Vault secrets before scheduling';
  end if;
end $$;
select cron.schedule('juggledude-leaderboard-notifications','*/5 * * * *',$job$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name='juggledude_project_url')
      || '/functions/v1/send-leaderboard-push',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' ||
      (select decrypted_secret from vault.decrypted_secrets where name='juggledude_practice_sender_secret')),
    body := '{"send":true}'::jsonb, timeout_milliseconds := 120000
  ) where (select enabled from private.leaderboard_push_config where singleton);
$job$);
-- After a successful authenticated dry run, activate and seed atomically:
-- begin;
-- update private.leaderboard_push_config set enabled=true where singleton;
-- select public.claim_leaderboard_pushes(false) - 'deliveries';
-- commit;
-- Pause: update private.leaderboard_push_config set enabled=false where singleton;
