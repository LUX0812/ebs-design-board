-- EBS 공교육디자인팀 공유 보드 — Supabase(Postgres) 스키마 v1.0 (2026-12-20)
-- 팀장 전용 평가앱 데이터(평가·정량점수·근태·비중 등)는 포함하지 않습니다.

create table if not exists public.meta (
  k text primary key,
  v text
);

create table if not exists public.users (
  key text primary key,
  name text,
  first_seen text,
  last_seen text,
  seen integer not null default 0
);

create table if not exists public.members (
  name text primary key,
  duty text not null default '',
  grade integer not null default 4,
  email text not null default '',
  mail_to text not null default '',
  note text not null default '',
  adjust numeric not null default 0,
  adjust_note text not null default '',
  ord integer not null default 0
);

create table if not exists public.tasks (
  id text primary key,
  title text not null,
  site text not null default '공통',
  category text not null default 'ui',
  assignee text not null default '',
  stage integer not null default 0,
  priority text not null default 'normal',
  created text not null default '',
  due text not null default '',
  source text not null default 'board',
  updated text not null default '',
  ord integer not null default 0
);

create table if not exists public.stages (
  task_id text not null references public.tasks(id) on delete cascade,
  stage integer not null,
  start_date text,
  end_date text,
  issue boolean not null default false,
  note text not null default '',
  primary key (task_id, stage)
);

create table if not exists public.leaves (
  id text primary key,
  member text not null,
  date text not null,
  kind text not null,
  hours integer not null,
  reason text not null default '',
  handover text not null default '',
  created text not null default '',
  source text not null default ''
);

create table if not exists public.notices (
  id text primary key,
  kind text not null default '공지',
  title text not null,
  body text not null default '',
  pinned boolean not null default false,
  author text not null default '',
  created text not null default ''
);

create table if not exists public.rules (
  id text primary key,
  keyword text not null,
  site text not null default '공통',
  category text not null default 'auto',
  enabled boolean not null default true,
  ord integer not null default 0
);

create table if not exists public.settings (
  k text primary key,
  v jsonb not null
);

-- Row Level Security: 팀 공용 계정(authenticated, team@ebsap.co.kr)만 접근, anon 전면 차단
do $$
declare t text;
begin
  foreach t in array array['meta','users','members','tasks','stages','leaves','notices','rules','settings']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on table public.%I from anon', t);
    execute format('revoke all on table public.%I from public', t);
    execute format('grant select, insert, update, delete on table public.%I to authenticated', t);
    execute format('drop policy if exists team_authenticated_all on public.%I', t);
    execute format($p$create policy team_authenticated_all on public.%I for all to authenticated using (coalesce(auth.jwt() ->> 'email', '') = 'team@ebsap.co.kr') with check (coalesce(auth.jwt() ->> 'email', '') = 'team@ebsap.co.kr')$p$, t);
  end loop;
end $$;

notify pgrst, 'reload schema';
