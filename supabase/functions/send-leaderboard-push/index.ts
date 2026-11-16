import { pushRuntime } from '../_shared/practice-push-runtime.ts';
import { leaderboardPushHandler } from '../_shared/leaderboard-push.ts';

const {db,provider,operatorSecret}=pushRuntime(5000,'leaderboard-update');
Deno.serve(leaderboardPushHandler(db,provider,operatorSecret));
