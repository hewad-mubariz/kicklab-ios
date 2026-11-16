#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")/.." && pwd)"
test_dir="$(mktemp -d /tmp/juggledude-backend.XXXXXX)"
cleanup() {
  pg_ctl -D "$test_dir/data" -m immediate stop >/dev/null 2>&1 || true
  rm -rf "$test_dir"
}
trap cleanup EXIT
initdb -D "$test_dir/data" --auth=trust --no-locale >/dev/null
pg_ctl -D "$test_dir/data" -l "$test_dir/postgres.log" -o "-F -h '' -k $test_dir -p 55549" start >/dev/null
psql -X -h "$test_dir" -p 55549 -d postgres -v ON_ERROR_STOP=1 \
  -f "$project_dir/supabase/tests/bootstrap-local.sql" \
  -f "$project_dir/supabase/migrations/202610090001_profiles_and_juggling.sql" \
  -f "$project_dir/supabase/migrations/202610090002_account_deletion.sql" \
  -f "$project_dir/supabase/migrations/202610100001_submission_limits.sql" \
  -f "$project_dir/supabase/migrations/202610110001_subscription_accounts.sql" \
  -f "$project_dir/supabase/tests/profiles_and_juggling.sql" \
  -f "$project_dir/supabase/tests/account_deletion.sql" \
  -f "$project_dir/supabase/tests/submission_limits.sql" \
  -f "$project_dir/supabase/tests/subscription_accounts.sql" \
  -f "$project_dir/supabase/migrations/202610180001_reviewed_leaderboard.sql" \
  -f "$project_dir/supabase/tests/reviewed_leaderboard.sql" \
  -f "$project_dir/supabase/migrations/202610220001_leaderboard_touch_review.sql" \
  -f "$project_dir/supabase/tests/leaderboard_touch_review.sql" \
  -f "$project_dir/supabase/migrations/202610220002_leaderboard_storage_limit.sql" \
  -f "$project_dir/supabase/tests/leaderboard_storage_limit.sql" \
  -f "$project_dir/supabase/migrations/202610230001_streak_leaderboard.sql" \
  -f "$project_dir/supabase/tests/streak_leaderboard.sql" \
  -f "$project_dir/supabase/migrations/202610260001_automatic_leaderboard_beta.sql" \
  -f "$project_dir/supabase/tests/automatic_leaderboard_beta.sql" \
  -f "$project_dir/supabase/tests/profile_auth_names_before.sql" \
  -f "$project_dir/supabase/migrations/202611030001_profile_auth_names.sql" \
  -f "$project_dir/supabase/tests/profile_auth_names.sql" \
  -f "$project_dir/supabase/migrations/202611080001_remote_practice_push.sql" \
  -f "$project_dir/supabase/tests/remote_practice_push.sql" \
  -f "$project_dir/supabase/migrations/202611080002_scheduled_practice_reminders.sql" \
  -f "$project_dir/supabase/migrations/202611080003_leaderboard_push_hooks.sql" \
  -f "$project_dir/supabase/tests/remote_practice_push.sql" \
  -f "$project_dir/supabase/tests/leaderboard_push_hooks.sql" \
  -f "$project_dir/supabase/tests/sunday_reminders_before.sql" \
  -f "$project_dir/supabase/migrations/202611090001_sunday_afternoon_reminders.sql" \
  -f "$project_dir/supabase/tests/sunday_reminders_after.sql" \
  -f "$project_dir/supabase/tests/scheduled_practice_reminders.sql" \
  -f "$project_dir/supabase/migrations/202611090002_leaderboard_pro_badges.sql" \
  -f "$project_dir/supabase/tests/automatic_leaderboard_beta.sql" \
  -f "$project_dir/supabase/tests/leaderboard_pro_badges.sql" \
  -f "$project_dir/supabase/migrations/202611160001_leaderboard_notifications.sql" \
  -f "$project_dir/supabase/tests/leaderboard_notifications.sql"
