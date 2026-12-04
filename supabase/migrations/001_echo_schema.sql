-- Echo database schema (already applied to the "echo" Supabase project).
-- Kept here as a record, and so the database can be rebuilt from scratch.

-- ===== PROFILES =====
create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  nickname text not null,
  country text,               -- ISO 3166-1 alpha-2, chosen by the player (optional)
  avatar text,                -- placeholder: avatar design not decided yet
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint nickname_length check (char_length(nickname) between 3 and 16),
  constraint nickname_trimmed check (nickname = btrim(nickname)),
  constraint nickname_chars check (nickname ~ '^[[:alnum:]_ .\-]+$'),
  constraint country_code check (country is null or country ~ '^[A-Z]{2}$')
);
create unique index profiles_nickname_unique on public.profiles (lower(nickname));

-- words the owner can add later to block in nicknames (not readable by players)
create table public.blocked_words (word text primary key);

create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;
create or replace function private.nickname_is_clean(n text)
returns boolean language sql stable security definer set search_path = '' as $$
  select not exists (select 1 from public.blocked_words b where position(lower(b.word) in lower(n)) > 0);
$$;
revoke all on function private.nickname_is_clean(text) from public, anon;
grant execute on function private.nickname_is_clean(text) to authenticated;
alter table public.profiles add constraint nickname_clean check (private.nickname_is_clean(nickname));

-- ===== SCORES (written only by the submit-score function) =====
create table public.best_scores (
  user_id uuid not null references public.profiles(id) on delete cascade,
  mode text not null check (mode in ('classic','blackout')),
  score integer not null check (score between 0 and 9999),
  updated_at timestamptz not null default now(),
  primary key (user_id, mode)
);
create index best_scores_mode_score on public.best_scores (mode, score desc);

create table public.daily_scores (
  user_id uuid not null references public.profiles(id) on delete cascade,
  day date not null,
  score integer not null check (score between 0 and 9999),
  created_at timestamptz not null default now(),
  primary key (user_id, day)
);
create index daily_scores_day_score on public.daily_scores (day, score desc);

-- ===== CLOUD SAVE =====
create table public.progress (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  constraint progress_size check (pg_column_size(data) < 20000)
);

-- ===== SUBMISSION LOG (server only) =====
create table public.score_submissions (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  mode text not null,
  score integer not null,
  duration_ms integer,
  accepted boolean not null,
  reason text,
  created_at timestamptz not null default now()
);
create index score_submissions_user_time on public.score_submissions (user_id, created_at desc);

-- ===== helpers =====
create or replace function public.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at = now(); return new; end; $$;
create trigger profiles_touch before update on public.profiles for each row execute function public.touch_updated_at();
create trigger progress_touch before update on public.progress for each row execute function public.touch_updated_at();

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, nickname)
  values (new.id, 'Player' || upper(substr(replace(new.id::text, '-', ''), 1, 6)))
  on conflict (id) do nothing;
  insert into public.progress (user_id) values (new.id) on conflict (user_id) do nothing;
  return new;
end; $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- keeps the higher score atomically (safe for simultaneous runs)
create or replace function public.record_best(p_user uuid, p_mode text, p_score integer)
returns table (best integer, improved boolean)
language plpgsql security definer set search_path = '' as $$
declare new_score integer;
begin
  insert into public.best_scores (user_id, mode, score)
  values (p_user, p_mode, p_score)
  on conflict (user_id, mode) do update
    set score = excluded.score, updated_at = now()
    where public.best_scores.score < excluded.score
  returning public.best_scores.score into new_score;
  if new_score is not null then
    return query select new_score, true;
  else
    return query select b.score, false from public.best_scores b where b.user_id = p_user and b.mode = p_mode;
  end if;
end; $$;
revoke all on function public.record_best(uuid, text, integer) from public, anon, authenticated;
grant execute on function public.record_best(uuid, text, integer) to service_role;

-- counts + records a submission in one locked step (rate limit can't be raced)
create or replace function public.claim_submission(p_user uuid, p_mode text, p_score integer, p_duration integer, p_limit integer)
returns bigint
language plpgsql security definer set search_path = '' as $$
declare n integer; new_id bigint;
begin
  perform pg_advisory_xact_lock(hashtext('echo-submit-' || p_user::text));
  select count(*) into n from public.score_submissions
   where user_id = p_user and created_at > now() - interval '1 minute';
  if n >= p_limit then
    if n < p_limit * 3 then
      insert into public.score_submissions (user_id, mode, score, duration_ms, accepted, reason)
      values (p_user, p_mode, p_score, p_duration, false, 'rate_limited');
    end if;
    return null;
  end if;
  insert into public.score_submissions (user_id, mode, score, duration_ms, accepted, reason)
  values (p_user, p_mode, p_score, p_duration, false, 'pending')
  returning id into new_id;
  return new_id;
end; $$;
revoke all on function public.claim_submission(uuid, text, integer, integer, integer) from public, anon, authenticated;
grant execute on function public.claim_submission(uuid, text, integer, integer, integer) to service_role;

-- ===== ROW LEVEL SECURITY =====
alter table public.profiles enable row level security;
alter table public.blocked_words enable row level security;
alter table public.best_scores enable row level security;
alter table public.daily_scores enable row level security;
alter table public.progress enable row level security;
alter table public.score_submissions enable row level security;

create policy "profiles are public" on public.profiles for select to anon, authenticated using (true);
create policy "best scores are public" on public.best_scores for select to anon, authenticated using (true);
create policy "daily scores are public" on public.daily_scores for select to anon, authenticated using (true);
create policy "edit own profile" on public.profiles for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);
create policy "read own progress" on public.progress for select to authenticated
  using ((select auth.uid()) = user_id);
create policy "insert own progress" on public.progress for insert to authenticated
  with check ((select auth.uid()) = user_id);
create policy "update own progress" on public.progress for update to authenticated
  using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);

revoke update on public.profiles from anon, authenticated;
grant update (nickname, country, avatar) on public.profiles to authenticated;
