-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase 전체 스키마 v3.0 (2026-12-20)
--   · 새 프로젝트에 처음부터 만들 때: 이 파일 전체를 SQL Editor에서 1회 실행
--   · 기존 v1/v2 프로젝트 업그레이드: migration_v2.sql → migration_v3.sql 순서로 실행
--   · 포함 범위: 팀 공유 보드 데이터만. 팀장 전용 평가(점수·비중·근태) 데이터 없음.
-- =====================================================================

-- [A] 기본 테이블 (v1)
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

-- [B] v2 확장: 개별 로그인 · 역할/권한 · RLS · 로그/코멘트/태그/알림 →
-- 1) members 확장 ------------------------------------------------------
alter table public.members
  add column if not exists auth_user_id uuid unique,
  add column if not exists email text,
  add column if not exists role text not null default 'member',
  add column if not exists can_view boolean not null default true,
  add column if not exists can_write boolean not null default true,
  add column if not exists can_edit boolean not null default true,
  add column if not exists status text not null default 'active',
  add column if not exists last_seen_at timestamptz,
  add column if not exists avatar_url text,
  add column if not exists status_msg text not null default '',
  add column if not exists main_sites text not null default '',
  add column if not exists phone_ext text not null default '';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'members_role_chk') then
    alter table public.members add constraint members_role_chk check (role in ('admin','member','viewer'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'members_status_chk') then
    alter table public.members add constraint members_status_chk check (status in ('active','invited','disabled'));
  end if;
end $$;

-- 2) tasks 확장: 시안 시작일 + 네임태그 ---------------------------------
alter table public.tasks
  add column if not exists draft_start_date text not null default '',
  add column if not exists tags text[] not null default '{}';

-- 3) 새 테이블 ---------------------------------------------------------
create table if not exists public.name_tags (
  id text primary key,
  label text not null,
  color text not null default '#3B6CF6',
  tooltip text not null default '',
  ord integer not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.top_alerts (
  id text primary key,
  message text not null,
  level text not null default 'urgent' check (level in ('urgent','notice')),
  active boolean not null default true,
  created_by text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.task_logs (
  id bigserial primary key,
  task_id text not null references public.tasks(id) on delete cascade,
  actor text not null default '',
  action text not null default '',
  detail text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists task_logs_task_idx on public.task_logs(task_id, created_at desc);

create table if not exists public.task_comments (
  id text primary key,
  task_id text not null references public.tasks(id) on delete cascade,
  author text not null default '',
  author_id uuid not null default auth.uid(),
  body text not null,
  created_at timestamptz not null default now()
);
create index if not exists task_comments_task_idx on public.task_comments(task_id, created_at);

-- 4) 도우미 함수 (SECURITY DEFINER: members RLS 재귀 방지) ---------------
create or replace function public.my_member()
returns public.members
language sql stable security definer set search_path = public
as $$ select m from public.members m where m.auth_user_id = auth.uid() limit 1 $$;

create or replace function public.my_name()
returns text
language sql stable security definer set search_path = public
as $$ select m.name from public.members m where m.auth_user_id = auth.uid() limit 1 $$;

create or replace function public.is_active_member()
returns boolean
language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.members m where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view) $$;

create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.members m where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view and m.role = 'admin') $$;

create or replace function public.can_write_board()
returns boolean
language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.members m where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view and m.can_write) $$;

create or replace function public.can_edit_board()
returns boolean
language sql stable security definer set search_path = public
as $$ select exists (select 1 from public.members m where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view and m.can_edit) $$;

create or replace function public.task_assignee(p_task_id text)
returns text
language sql stable security definer set search_path = public
as $$ select t.assignee from public.tasks t where t.id = p_task_id $$;

create or replace function public.can_modify_task(p_task_id text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.members m join public.tasks t on t.id = p_task_id
    where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view
      and (m.can_edit or (m.can_write and t.assignee = m.name))
  )
$$;

create or replace function public.activate_my_invite()
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  update public.members set status = 'active'
   where auth_user_id = auth.uid() and status = 'invited';
  return found;
end $$;

revoke all on function public.my_member() from public, anon;
revoke all on function public.my_name() from public, anon;
revoke all on function public.is_active_member() from public, anon;
revoke all on function public.is_admin() from public, anon;
revoke all on function public.can_write_board() from public, anon;
revoke all on function public.can_edit_board() from public, anon;
revoke all on function public.task_assignee(text) from public, anon;
revoke all on function public.can_modify_task(text) from public, anon;
revoke all on function public.activate_my_invite() from public, anon;
grant execute on function public.my_member() to authenticated;
grant execute on function public.my_name() to authenticated;
grant execute on function public.is_active_member() to authenticated;
grant execute on function public.is_admin() to authenticated;
grant execute on function public.can_write_board() to authenticated;
grant execute on function public.can_edit_board() to authenticated;
grant execute on function public.task_assignee(text) to authenticated;
grant execute on function public.can_modify_task(text) to authenticated;
grant execute on function public.activate_my_invite() to authenticated;

-- 5) 자동 기록 트리거 ---------------------------------------------------
-- 5a) 업무 생성·변경 활동 로그
create or replace function public.log_task_change()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_actor text;
  v_labels text[] := array['할 일','시안','검토','수정','완료'];
  v_tags text;
begin
  if auth.uid() is not null then
    select name into v_actor from public.members where auth_user_id = auth.uid();
  end if;
  v_actor := coalesce(v_actor, '시스템');

  if tg_op = 'INSERT' then
    insert into public.task_logs(task_id, actor, action, detail)
    values (new.id, v_actor, 'create', '업무를 만들었습니다');
    return new;
  elsif tg_op = 'UPDATE' then
    if new.stage is distinct from old.stage then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'stage',
        '단계 이동: ' || coalesce(v_labels[old.stage + 1], old.stage::text) || ' → ' || coalesce(v_labels[new.stage + 1], new.stage::text));
    end if;
    if new.title is distinct from old.title then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'title', '업무명 변경: ' || left(old.title, 80) || ' → ' || left(new.title, 80));
    end if;
    if new.assignee is distinct from old.assignee then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'assignee',
        '담당자 변경: ' || coalesce(nullif(old.assignee, ''), '미지정') || ' → ' || coalesce(nullif(new.assignee, ''), '미지정'));
    end if;
    if new.draft_start_date is distinct from old.draft_start_date then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '시안 시작일 변경: ' || coalesce(nullif(old.draft_start_date, ''), '미정') || ' → ' || coalesce(nullif(new.draft_start_date, ''), '미정'));
    end if;
    if new.due is distinct from old.due then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '완료 예정일 변경: ' || coalesce(nullif(old.due, ''), '미정') || ' → ' || coalesce(nullif(new.due, ''), '미정'));
    end if;
    if new.site is distinct from old.site then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'site', '사이트 변경: ' || old.site || ' → ' || new.site);
    end if;
    if new.category is distinct from old.category then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'category', '갈래 변경: ' || old.category || ' → ' || new.category);
    end if;
    if new.tags is distinct from old.tags then
      select string_agg(label, ', ' order by label) into v_tags
        from public.name_tags where id = any(coalesce(new.tags, '{}'::text[]));
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'tags', '태그 변경: ' || coalesce(nullif(v_tags, ''), '없음'));
    end if;
    return new;
  end if;
  return null;
end $$;

drop trigger if exists trg_tasks_log on public.tasks;
create trigger trg_tasks_log after insert or update on public.tasks
  for each row execute function public.log_task_change();

-- 5b) 구성원 권한 필드 보호 (일반 팀원은 프로필 4개 필드만 수정 가능)
create or replace function public.guard_member_update()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.role is distinct from old.role
       or new.can_view is distinct from old.can_view
       or new.can_write is distinct from old.can_write
       or new.can_edit is distinct from old.can_edit
       or new.auth_user_id is distinct from old.auth_user_id
       or new.name is distinct from old.name
       or new.email is distinct from old.email
       or new.duty is distinct from old.duty
       or new.grade is distinct from old.grade
       or new.adjust is distinct from old.adjust
       or new.adjust_note is distinct from old.adjust_note
       or new.mail_to is distinct from old.mail_to
       or new.note is distinct from old.note
       or new.ord is distinct from old.ord then
      raise exception '권한 정보는 팀장만 변경할 수 있습니다.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_members_guard on public.members;
create trigger trg_members_guard before update on public.members
  for each row execute function public.guard_member_update();

-- 5c) 공지 필독 고정은 팀장만
create or replace function public.guard_notice_pin()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if tg_op = 'INSERT' and new.pinned and not public.is_admin() then
    raise exception '필독 고정은 팀장만 설정할 수 있습니다.' using errcode = '42501';
  end if;
  if tg_op = 'UPDATE' and new.pinned is distinct from old.pinned and not public.is_admin() then
    raise exception '필독 고정은 팀장만 설정할 수 있습니다.' using errcode = '42501';
  end if;
  return new;
end $$;

drop trigger if exists trg_notices_pin_guard on public.notices;
create trigger trg_notices_pin_guard before insert or update on public.notices
  for each row execute function public.guard_notice_pin();

-- 6) RLS ----------------------------------------------------------------
-- 6a) members
alter table public.members enable row level security;
revoke all on table public.members from anon;
revoke all on table public.members from public;
revoke all on table public.members from authenticated;
grant select on table public.members to authenticated;
grant update (avatar_url, status_msg, main_sites, phone_ext, last_seen_at) on table public.members to authenticated;
drop policy if exists team_authenticated_all on public.members;
drop policy if exists members_select on public.members;
drop policy if exists members_self_update on public.members;
create policy members_select on public.members for select to authenticated
  using (public.is_active_member() or auth_user_id = auth.uid());
create policy members_self_update on public.members for update to authenticated
  using (auth_user_id = auth.uid() and status in ('active','invited'))
  with check (auth_user_id = auth.uid() and status in ('active','invited'));

-- 6b) tasks
alter table public.tasks enable row level security;
revoke all on table public.tasks from anon;
revoke all on table public.tasks from public;
revoke all on table public.tasks from authenticated;
grant select, insert, update, delete on table public.tasks to authenticated;
drop policy if exists team_authenticated_all on public.tasks;
drop policy if exists tasks_select on public.tasks;
drop policy if exists tasks_insert on public.tasks;
drop policy if exists tasks_update on public.tasks;
drop policy if exists tasks_delete on public.tasks;
create policy tasks_select on public.tasks for select to authenticated
  using (public.is_active_member());
create policy tasks_insert on public.tasks for insert to authenticated
  with check (public.can_write_board());
create policy tasks_update on public.tasks for update to authenticated
  using (public.can_edit_board() or (public.can_write_board() and assignee = public.my_name()))
  with check (public.can_edit_board() or (public.can_write_board() and assignee = public.my_name()));
create policy tasks_delete on public.tasks for delete to authenticated
  using (public.can_edit_board());

-- 6c) stages
alter table public.stages enable row level security;
revoke all on table public.stages from anon;
revoke all on table public.stages from public;
revoke all on table public.stages from authenticated;
grant select, insert, update, delete on table public.stages to authenticated;
drop policy if exists team_authenticated_all on public.stages;
drop policy if exists stages_select on public.stages;
drop policy if exists stages_insert on public.stages;
drop policy if exists stages_update on public.stages;
drop policy if exists stages_delete on public.stages;
create policy stages_select on public.stages for select to authenticated
  using (public.is_active_member());
create policy stages_insert on public.stages for insert to authenticated
  with check (public.can_modify_task(task_id));
create policy stages_update on public.stages for update to authenticated
  using (public.can_modify_task(task_id))
  with check (public.can_modify_task(task_id));
create policy stages_delete on public.stages for delete to authenticated
  using (public.can_modify_task(task_id));

-- 6d) leaves
alter table public.leaves enable row level security;
revoke all on table public.leaves from anon;
revoke all on table public.leaves from public;
revoke all on table public.leaves from authenticated;
grant select, insert, update, delete on table public.leaves to authenticated;
drop policy if exists team_authenticated_all on public.leaves;
drop policy if exists leaves_select on public.leaves;
drop policy if exists leaves_insert on public.leaves;
drop policy if exists leaves_update on public.leaves;
drop policy if exists leaves_delete on public.leaves;
-- v4 (#12017): 휴가 개인정보 보호 — 팀장(admin) 또는 본인 행만 조회·수정
create policy leaves_select on public.leaves for select to authenticated
  using (public.is_admin() or member = public.my_name());
create policy leaves_insert on public.leaves for insert to authenticated
  with check (public.is_admin() or (public.can_write_board() and member = public.my_name()));
create policy leaves_update on public.leaves for update to authenticated
  using (public.is_admin() or (public.can_write_board() and member = public.my_name()))
  with check (public.is_admin() or (public.can_write_board() and member = public.my_name()));
create policy leaves_delete on public.leaves for delete to authenticated
  using (public.is_admin() or (public.can_write_board() and member = public.my_name()));

-- 6e) notices
alter table public.notices enable row level security;
revoke all on table public.notices from anon;
revoke all on table public.notices from public;
revoke all on table public.notices from authenticated;
grant select, insert, update, delete on table public.notices to authenticated;
drop policy if exists team_authenticated_all on public.notices;
drop policy if exists notices_select on public.notices;
drop policy if exists notices_insert on public.notices;
drop policy if exists notices_update on public.notices;
drop policy if exists notices_delete on public.notices;
create policy notices_select on public.notices for select to authenticated
  using (public.is_active_member());
create policy notices_insert on public.notices for insert to authenticated
  with check (public.can_edit_board());
create policy notices_update on public.notices for update to authenticated
  using (public.can_edit_board()) with check (public.can_edit_board());
create policy notices_delete on public.notices for delete to authenticated
  using (public.can_edit_board());

-- 6f) rules
alter table public.rules enable row level security;
revoke all on table public.rules from anon;
revoke all on table public.rules from public;
revoke all on table public.rules from authenticated;
grant select, insert, update, delete on table public.rules to authenticated;
drop policy if exists team_authenticated_all on public.rules;
drop policy if exists rules_select on public.rules;
drop policy if exists rules_insert on public.rules;
drop policy if exists rules_update on public.rules;
drop policy if exists rules_delete on public.rules;
create policy rules_select on public.rules for select to authenticated
  using (public.is_active_member());
create policy rules_insert on public.rules for insert to authenticated
  with check (public.can_edit_board());
create policy rules_update on public.rules for update to authenticated
  using (public.can_edit_board()) with check (public.can_edit_board());
create policy rules_delete on public.rules for delete to authenticated
  using (public.can_edit_board());

-- 6g) settings (연차 기준 등: 읽기 활성 팀원, 쓰기 팀장만)
alter table public.settings enable row level security;
revoke all on table public.settings from anon;
revoke all on table public.settings from public;
revoke all on table public.settings from authenticated;
grant select, insert, update, delete on table public.settings to authenticated;
drop policy if exists team_authenticated_all on public.settings;
drop policy if exists settings_select on public.settings;
drop policy if exists settings_admin on public.settings;
create policy settings_select on public.settings for select to authenticated
  using (public.is_active_member());
create policy settings_admin on public.settings for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 6h) meta
alter table public.meta enable row level security;
revoke all on table public.meta from anon;
revoke all on table public.meta from public;
revoke all on table public.meta from authenticated;
grant select, insert, update, delete on table public.meta to authenticated;
drop policy if exists team_authenticated_all on public.meta;
drop policy if exists meta_select on public.meta;
drop policy if exists meta_admin on public.meta;
create policy meta_select on public.meta for select to authenticated
  using (public.is_active_member());
create policy meta_admin on public.meta for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 6i) users (구 기기 접속 기록: 팀장만 읽기, 쓰기 없음)
alter table public.users enable row level security;
revoke all on table public.users from anon;
revoke all on table public.users from public;
revoke all on table public.users from authenticated;
grant select on table public.users to authenticated;
drop policy if exists team_authenticated_all on public.users;
drop policy if exists users_admin_select on public.users;
create policy users_admin_select on public.users for select to authenticated
  using (public.is_admin());

-- 6j) name_tags (읽기 활성 팀원, 쓰기 팀장만)
alter table public.name_tags enable row level security;
revoke all on table public.name_tags from anon;
revoke all on table public.name_tags from public;
revoke all on table public.name_tags from authenticated;
grant select, insert, update, delete on table public.name_tags to authenticated;
drop policy if exists name_tags_select on public.name_tags;
drop policy if exists name_tags_admin on public.name_tags;
create policy name_tags_select on public.name_tags for select to authenticated
  using (public.is_active_member());
create policy name_tags_admin on public.name_tags for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 6k) top_alerts (읽기 활성 팀원, 쓰기 팀장만)
alter table public.top_alerts enable row level security;
revoke all on table public.top_alerts from anon;
revoke all on table public.top_alerts from public;
revoke all on table public.top_alerts from authenticated;
grant select, insert, update, delete on table public.top_alerts to authenticated;
drop policy if exists top_alerts_select on public.top_alerts;
drop policy if exists top_alerts_admin on public.top_alerts;
create policy top_alerts_select on public.top_alerts for select to authenticated
  using (public.is_active_member());
create policy top_alerts_admin on public.top_alerts for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 6l) task_logs (활성 팀원 읽기, 추가는 트리거만 — 클라이언트 쓰기 불가)
alter table public.task_logs enable row level security;
revoke all on table public.task_logs from anon;
revoke all on table public.task_logs from public;
revoke all on table public.task_logs from authenticated;
grant select on table public.task_logs to authenticated;
drop policy if exists task_logs_select on public.task_logs;
create policy task_logs_select on public.task_logs for select to authenticated
  using (public.is_active_member());
grant usage, select on sequence public.task_logs_id_seq to authenticated;

-- 6m) task_comments (활성 팀원 읽기, 쓰기 권한자 작성, 본인/팀장만 수정·삭제)
alter table public.task_comments enable row level security;
revoke all on table public.task_comments from anon;
revoke all on table public.task_comments from public;
revoke all on table public.task_comments from authenticated;
grant select, insert, update, delete on table public.task_comments to authenticated;
drop policy if exists task_comments_select on public.task_comments;
drop policy if exists task_comments_insert on public.task_comments;
drop policy if exists task_comments_update on public.task_comments;
drop policy if exists task_comments_delete on public.task_comments;
create policy task_comments_select on public.task_comments for select to authenticated
  using (public.is_active_member());
create policy task_comments_insert on public.task_comments for insert to authenticated
  with check (public.can_write_board() and author = public.my_name() and author_id = auth.uid());
create policy task_comments_update on public.task_comments for update to authenticated
  using ((author_id = auth.uid() and public.can_write_board()) or public.is_admin())
  with check ((author_id = auth.uid() and public.can_write_board()) or public.is_admin());
create policy task_comments_delete on public.task_comments for delete to authenticated
  using (author_id = auth.uid() or public.is_admin());

-- 7) Storage: avatars 버킷 (프로필 사진) --------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 2097152, array['image/png','image/jpeg','image/webp','image/gif'])
on conflict (id) do update set public = true, file_size_limit = 2097152,
  allowed_mime_types = array['image/png','image/jpeg','image/webp','image/gif'];

drop policy if exists avatars_public_read on storage.objects;
create policy avatars_public_read on storage.objects for select
  using (bucket_id = 'avatars');
drop policy if exists avatars_member_insert on storage.objects;
create policy avatars_member_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_member());
drop policy if exists avatars_member_update on storage.objects;
create policy avatars_member_update on storage.objects for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_member())
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_member());
drop policy if exists avatars_member_delete on storage.objects;
create policy avatars_member_delete on storage.objects for delete to authenticated
  using (bucket_id = 'avatars' and ((storage.foldername(name))[1] = auth.uid()::text or public.is_admin()));

-- 8) 초기 값 ------------------------------------------------------------
-- 역할: 완재=팀장(admin), 나머지=팀원(member). 역할·권한은 팀장이 [팀원·권한 관리]에서 조정.
update public.members set role = 'admin', can_view = true, can_write = true, can_edit = true, status = 'active' where name = '완재';
update public.members set role = 'member', can_view = true, can_write = true, can_edit = true, status = 'active' where name in ('원경','지영');
update public.members set role = 'member', can_view = true, can_write = true, can_edit = false, status = 'active' where name in ('지수','명희','혜란');

-- 네임태그 기본 예시 (팀장이 편집·삭제 가능)
insert into public.name_tags (id, label, color, tooltip, ord) values
  ('urgent',  '긴급',    '#EF4444', '당일 우선 처리해야 하는 건', 1),
  ('external','외부요청', '#F97316', '사이트 담당자·외부 부서에서 들어온 요청', 2),
  ('review',  '검수중',   '#8B5CF6', '팀장·담당자 검수 또는 컨펌 대기 중', 3)
on conflict (id) do nothing;

-- 상단 알림 예시 1건 (팀장이 편집·삭제 가능)
insert into public.top_alerts (id, message, level, active, created_by) values
  ('welcome_v2', '팀 공유 보드가 개인 이메일 로그인으로 개편되었습니다. [내 공간]에서 내 네임카드를 채워 주세요.', 'notice', true, '완재')
on conflict (id) do nothing;

-- 팀 공용 계정(team@ebsap.co.kr)은 더 이상 사용하지 않습니다: 로그인 차단
update auth.users set banned_until = now() + interval '100 years' where email = 'team@ebsap.co.kr';


-- [C] v3 확장: 편집 가능한 진행단계 · 하위업무/업무성격 템플릿 · 요청부서/수정회차 · 보류/딜레이 사유 · 타임라인 말머리
-- 1) 진행 단계(워크플로) — 팀장이 이름·부제·색상·순서 편집 ----------------
create table if not exists public.workflow_stages (
  idx integer primary key,
  name text not null,
  sub text not null default '',
  color text not null default '#7C5CFA',
  is_done boolean not null default false,
  ord integer not null default 0,
  created_at timestamptz not null default now()
);

insert into public.workflow_stages (idx, name, sub, color, is_done, ord) values
  (0, '할 일', '요청·대기', '#7C7896', false, 0),
  (1, '시안', '시안·제작중', '#C25E00', false, 1),
  (2, '검토', '검수·검토', '#6243E8', false, 2),
  (3, '수정', '수정·반영', '#D93848', false, 3),
  (4, '완료', '완료', '#15803D', true, 4)
on conflict (idx) do nothing;

alter table public.workflow_stages enable row level security;
revoke all on table public.workflow_stages from anon;
revoke all on table public.workflow_stages from public;
revoke all on table public.workflow_stages from authenticated;
grant select, insert, update, delete on table public.workflow_stages to authenticated;
drop policy if exists workflow_stages_select on public.workflow_stages;
drop policy if exists workflow_stages_admin on public.workflow_stages;
create policy workflow_stages_select on public.workflow_stages for select to authenticated
  using (public.is_active_member());
create policy workflow_stages_admin on public.workflow_stages for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 2) tasks 확장: 요청 부서 · 수정 회차 · 업무 성격 · 보류 · 딜레이 사유 ------
alter table public.tasks
  add column if not exists request_dept text not null default '',
  add column if not exists revision_round integer not null default 0,
  add column if not exists task_type text not null default '',
  add column if not exists hold boolean not null default false,
  add column if not exists delay_kind text not null default '',
  add column if not exists delay_reason text not null default '';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'tasks_delay_kind_chk') then
    alter table public.tasks add constraint tasks_delay_kind_chk
      check (delay_kind in ('', 'issue', 'external'));
  end if;
end $$;

-- 3) 하위업무(체크리스트) -------------------------------------------------
create table if not exists public.task_subtasks (
  id text primary key,
  task_id text not null references public.tasks(id) on delete cascade,
  title text not null,
  done boolean not null default false,
  ord integer not null default 0,
  created_by text not null default '',
  created_at timestamptz not null default now()
);
create index if not exists task_subtasks_task_idx on public.task_subtasks(task_id, ord);

alter table public.task_subtasks enable row level security;
revoke all on table public.task_subtasks from anon;
revoke all on table public.task_subtasks from public;
revoke all on table public.task_subtasks from authenticated;
grant select, insert, update, delete on table public.task_subtasks to authenticated;
drop policy if exists task_subtasks_select on public.task_subtasks;
drop policy if exists task_subtasks_insert on public.task_subtasks;
drop policy if exists task_subtasks_update on public.task_subtasks;
drop policy if exists task_subtasks_delete on public.task_subtasks;
create policy task_subtasks_select on public.task_subtasks for select to authenticated
  using (public.is_active_member());
create policy task_subtasks_insert on public.task_subtasks for insert to authenticated
  with check (public.can_write_board());
create policy task_subtasks_update on public.task_subtasks for update to authenticated
  using (public.can_write_board())
  with check (public.can_write_board());
create policy task_subtasks_delete on public.task_subtasks for delete to authenticated
  using (public.can_modify_task(task_id) or public.is_admin());

-- 4) 업무 성격별 기본 하위업무 템플릿 -------------------------------------
create table if not exists public.task_type_templates (
  id text primary key,
  name text not null,
  color text not null default '#7C5CFA',
  subtasks text[] not null default '{}',
  ord integer not null default 0,
  created_at timestamptz not null default now()
);

insert into public.task_type_templates (id, name, color, subtasks, ord) values
  ('event',   '이벤트',   '#7C5CFA', array['PC 시안','모바일 화면 작업','배너 작업'], 1),
  ('lecture', '강좌',     '#C25E00', array['PC 시안','모바일 화면 작업','배너 작업'], 2),
  ('banner',  '단독 배너','#6243E8', '{}'::text[], 3),
  ('edit',    '단순 수정', '#0E9F6E', '{}'::text[], 4)
on conflict (id) do nothing;

alter table public.task_type_templates enable row level security;
revoke all on table public.task_type_templates from anon;
revoke all on table public.task_type_templates from public;
revoke all on table public.task_type_templates from authenticated;
grant select, insert, update, delete on table public.task_type_templates to authenticated;
drop policy if exists task_type_templates_select on public.task_type_templates;
drop policy if exists task_type_templates_admin on public.task_type_templates;
create policy task_type_templates_select on public.task_type_templates for select to authenticated
  using (public.is_active_member());
create policy task_type_templates_admin on public.task_type_templates for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- 5) 코멘트 말머리(타임라인 필터) -----------------------------------------
alter table public.task_comments add column if not exists category text not null default '피드백';

-- 6) 단계 이름 조회 함수 + 활동 로그 트리거 갱신 ---------------------------
create or replace function public.stage_name(p_idx integer)
returns text
language sql stable security definer set search_path = public
as $$ select coalesce((select s.name from public.workflow_stages s where s.idx = p_idx), '단계 ' || p_idx::text) $$;
revoke all on function public.stage_name(integer) from public, anon;
grant execute on function public.stage_name(integer) to authenticated;

create or replace function public.log_task_change()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_actor text;
  v_tags text;
  v_dk text;
begin
  if auth.uid() is not null then
    select name into v_actor from public.members where auth_user_id = auth.uid();
  end if;
  v_actor := coalesce(v_actor, '시스템');

  if tg_op = 'INSERT' then
    insert into public.task_logs(task_id, actor, action, detail)
    values (new.id, v_actor, 'create', '업무를 만들었습니다');
    return new;
  elsif tg_op = 'UPDATE' then
    if new.stage is distinct from old.stage then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'stage',
        '단계 이동: ' || public.stage_name(old.stage) || ' → ' || public.stage_name(new.stage));
    end if;
    if new.title is distinct from old.title then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'title', '업무명 변경: ' || left(old.title, 80) || ' → ' || left(new.title, 80));
    end if;
    if new.assignee is distinct from old.assignee then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'assignee',
        '담당자 변경: ' || coalesce(nullif(old.assignee, ''), '미지정') || ' → ' || coalesce(nullif(new.assignee, ''), '미지정'));
    end if;
    if new.draft_start_date is distinct from old.draft_start_date then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '시안 시작일 변경: ' || coalesce(nullif(old.draft_start_date, ''), '미정') || ' → ' || coalesce(nullif(new.draft_start_date, ''), '미정'));
    end if;
    if new.due is distinct from old.due then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '완료 예정일 변경: ' || coalesce(nullif(old.due, ''), '미정') || ' → ' || coalesce(nullif(new.due, ''), '미정'));
    end if;
    if new.site is distinct from old.site then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'site', '사이트 변경: ' || old.site || ' → ' || new.site);
    end if;
    if new.category is distinct from old.category then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'category', '갈래 변경: ' || old.category || ' → ' || new.category);
    end if;
    if new.tags is distinct from old.tags then
      select string_agg(label, ', ' order by label) into v_tags
        from public.name_tags where id = any(coalesce(new.tags, '{}'::text[]));
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'tags', '태그 변경: ' || coalesce(nullif(v_tags, ''), '없음'));
    end if;
    if new.request_dept is distinct from old.request_dept then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'dept',
        '요청 부서 변경: ' || coalesce(nullif(old.request_dept, ''), '없음') || ' → ' || coalesce(nullif(new.request_dept, ''), '없음'));
    end if;
    if new.revision_round is distinct from old.revision_round then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'revision',
        '수정 회차 변경: ' || old.revision_round || '회차 → ' || new.revision_round || '회차');
    end if;
    if new.task_type is distinct from old.task_type then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'type',
        '업무 성격 변경: ' || coalesce(nullif(old.task_type, ''), '없음') || ' → ' || coalesce(nullif(new.task_type, ''), '없음'));
    end if;
    if new.hold is distinct from old.hold then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'hold',
        case when new.hold then '보류(일정 멈춤) 설정' else '보류(일정 멈춤) 해제' end);
    end if;
    if new.delay_kind is distinct from old.delay_kind or new.delay_reason is distinct from old.delay_reason then
      v_dk := case new.delay_kind when 'issue' then '딜레이 이슈' when 'external' then '타 파트 자료 대기' else '해당 없음' end;
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'delay',
        '딜레이 사유: ' || v_dk || case when coalesce(new.delay_reason, '') <> '' then ' — ' || left(new.delay_reason, 120) else '' end);
    end if;
    return new;
  end if;
  return null;
end $$;


-- 9) service_role(Edge Function 전용) 권한: 모든 테이블·시퀀스·함수 접근 (RLS 우회)
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;

-- =====================================================================
-- v4 (#12017): 휴가 개인정보 보호 RPC + members 컬럼 최소 권한
-- =====================================================================
create or replace function public.leave_slots()
returns table (member text, date text, kind text)
language sql stable security definer set search_path = public
as $$
  select l.member, l.date, l.kind
    from public.leaves l
   where public.is_active_member()
   order by l.date, l.member
$$;

create or replace function public.my_leave_total()
returns numeric
language sql stable security definer set search_path = public
as $$
  select greatest(0,
    coalesce((select case when s.v ~ '^[0-9]+(\.[0-9]+)?$' then s.v::numeric end
                from public.settings s where s.k = 'annual_base'), 16)
    + coalesce((select m.adjust from public.members m
                 where m.auth_user_id = auth.uid() limit 1), 0)
  )
$$;

create or replace function public.admin_members()
returns setof public.members
language sql stable security definer set search_path = public
as $$
  select m.* from public.members m where public.is_admin() order by m.ord
$$;

revoke all on function public.leave_slots() from public, anon, authenticated;
revoke all on function public.my_leave_total() from public, anon, authenticated;
revoke all on function public.admin_members() from public, anon, authenticated;
grant execute on function public.leave_slots() to authenticated;
grant execute on function public.my_leave_total() to authenticated;
grant execute on function public.admin_members() to authenticated;

-- 비관리자는 민감 컬럼(adjust·adjust_note·note·mail_to)을 REST로 읽을 수 없음 (팀장은 admin_members() RPC)
revoke select on table public.members from authenticated;
grant select (name, duty, grade, email, role, can_view, can_write, can_edit, status,
              last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id)
  on table public.members to authenticated;

notify pgrst, 'reload schema';


-- =====================================================================
-- v5 (#v5 전면 개편): 업무배정 권한(can_assign) · 단계 5단계 개편 · 화면 표시 설정
--   · 기존 v3/v4 프로젝트: supabase/migration_v5.sql 을 1회 실행하세요.
-- =====================================================================
alter table public.members add column if not exists can_assign boolean not null default false;
update public.members set can_assign = true where role = 'admin' and can_assign = false;

create or replace function public.can_assign_board()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.members m
     where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view
       and (m.role = 'admin' or m.can_assign)
  )
$$;
revoke all on function public.can_assign_board() from public, anon;
grant execute on function public.can_assign_board() to authenticated;

create or replace function public.guard_task_assign()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is not null and not public.can_assign_board() then
    if tg_op = 'INSERT' then
      if coalesce(new.assignee, '') <> '' and new.assignee is distinct from public.my_name() then
        raise exception '업무 배정 권한이 없습니다. 팀장에게 업무배정 권한을 요청해 주세요.' using errcode = '42501';
      end if;
    elsif new.assignee is distinct from old.assignee then
      raise exception '업무 배정 권한이 없습니다. 팀장에게 업무배정 권한을 요청해 주세요.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists trg_tasks_assign_guard on public.tasks;
create trigger trg_tasks_assign_guard before insert or update on public.tasks
  for each row execute function public.guard_task_assign();

create or replace function public.guard_member_update()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.role is distinct from old.role
       or new.can_view is distinct from old.can_view
       or new.can_write is distinct from old.can_write
       or new.can_edit is distinct from old.can_edit
       or new.can_assign is distinct from old.can_assign
       or new.auth_user_id is distinct from old.auth_user_id
       or new.name is distinct from old.name
       or new.email is distinct from old.email
       or new.duty is distinct from old.duty
       or new.grade is distinct from old.grade
       or new.adjust is distinct from old.adjust
       or new.adjust_note is distinct from old.adjust_note
       or new.mail_to is distinct from old.mail_to
       or new.note is distinct from old.note
       or new.ord is distinct from old.ord then
      raise exception '권한 정보는 팀장만 변경할 수 있습니다.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

create or replace function public.admin_set_permissions(
  p_name text, p_role text default null, p_can_view boolean default null,
  p_can_write boolean default null, p_can_edit boolean default null, p_can_assign boolean default null
)
returns setof public.members
language plpgsql security definer set search_path = public
as $$
declare
  t public.members; v_role text; v_view boolean; v_write boolean; v_edit boolean; v_assign boolean; n_admin integer;
begin
  if not public.is_admin() then raise exception '권한이 없습니다.' using errcode = '42501'; end if;
  select * into t from public.members where name = p_name;
  if not found then raise exception '해당 이름의 구성원이 없습니다.' using errcode = 'P0002'; end if;
  v_role := coalesce(nullif(p_role, ''), t.role);
  if v_role not in ('admin', 'member', 'viewer') then raise exception '역할이 올바르지 않습니다.' using errcode = '22023'; end if;
  v_view := coalesce(p_can_view, t.can_view);
  v_write := coalesce(p_can_write, t.can_write);
  v_edit := coalesce(p_can_edit, t.can_edit);
  v_assign := coalesce(p_can_assign, t.can_assign);
  if v_edit and not v_write then raise exception '편집·삭제 권한은 업무등록 권한이 있을 때만 켤 수 있습니다.' using errcode = '22023'; end if;
  if p_name = public.my_name() and (v_role <> 'admin' or not v_view) then
    raise exception '본인(팀장) 계정의 팀장 권한·보기 권한은 해제할 수 없습니다.' using errcode = '22023';
  end if;
  if t.role = 'admin' and v_role <> 'admin' then
    select count(*) into n_admin from public.members where role = 'admin' and status = 'active';
    if n_admin <= 1 then raise exception '마지막 팀장 계정은 팀장 권한을 해제할 수 없습니다.' using errcode = '22023'; end if;
  end if;
  update public.members set role = v_role, can_view = v_view, can_write = v_write, can_edit = v_edit, can_assign = v_assign where name = p_name;
  return query select * from public.members where name = p_name;
end $$;
revoke all on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) to authenticated;

revoke select on table public.members from authenticated;
grant select (name, duty, grade, email, role, can_view, can_write, can_edit, can_assign, status,
              last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id)
  on table public.members to authenticated;

update public.workflow_stages set name = '할 일', sub = '요청·대기', color = '#7C7896', is_done = false, ord = 0 where idx = 0;
update public.workflow_stages set name = '시안', sub = '시안·제작중', color = '#C25E00', is_done = false, ord = 1 where idx = 1;
update public.workflow_stages set name = '컨펌수정', sub = '검수·컨펌·수정', color = '#6243E8', is_done = false, ord = 2 where idx = 2;
update public.workflow_stages set name = '후속작업', sub = '후속·마무리', color = '#D93848', is_done = false, ord = 3 where idx = 3;
update public.workflow_stages set name = '완료', sub = '완료', color = '#15803D', is_done = true, ord = 4 where idx = 4;

insert into public.settings (k, v) values (
  'ui_config',
  '{"tabs":{"dashboard":true,"board":true,"leave":true,"notice":true},"features":{"briefing":true,"alerts":true,"stage_dist":true,"leave_mail":true}}'::jsonb
) on conflict (k) do nothing;

grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;
notify pgrst, 'reload schema';


-- =====================================================================
-- v6 (#18 팀장 전용 기본 업무 진행 성적표 & 한줄평): 평가 한줄평 저장 테이블
--   · 팀장(활성 admin)만 RLS 로 조회·저장 가능 (팀원·미리보기 접근 불가)
--   · 상세 점수·역량 비중·리포트는 별도 [팀장전용] 업무평가 앱에서 관리
-- =====================================================================
create table if not exists public.member_eval_notes (
  member text primary key,
  note text not null default '',
  updated_by text not null default '',
  updated_at timestamptz not null default now()
);
alter table public.member_eval_notes enable row level security;
revoke all on table public.member_eval_notes from anon, public, authenticated;
grant select, insert, update, delete on table public.member_eval_notes to authenticated;
drop policy if exists member_eval_notes_admin on public.member_eval_notes;
create policy member_eval_notes_admin on public.member_eval_notes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
grant all on table public.member_eval_notes to service_role;
notify pgrst, 'reload schema';


-- ===== v7~v10 (2026-12-20): 화면 메모 · 권한 모델 단순화 · 연도별 보기/활동 기록은 프런트 전용 =====

-- ---------- migration_v7.sql ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v7 마이그레이션 (2026-12-20)
--   #19 팀장 전용 "📌 화면 메모" — 화면 피드백 핀/메모 저장 테이블
--   · leader_ui_pins: 팀장이 웹 보드 화면의 특정 위치에 남기는 수정 요청 메모
--     (탭·보기 방식·PC/모바일·상대 좌표·가까운 섹션/요소·메모 내용·해결 여부)
--   · RLS: 팀장(활성 admin = 완재 팀장 계정)만 SELECT/INSERT/UPDATE/DELETE 가능
--     (일반 팀원·열람 계정은 조회 0행, 쓰기 403 — UI에서도 팀장 외 완전 숨김)
-- =====================================================================
create table if not exists public.leader_ui_pins (
  id text primary key,
  tab text not null default 'dashboard',
  tab_label text not null default '',
  viewmode text not null default 'pc'
    constraint leader_ui_pins_viewmode_chk check (viewmode in ('pc', 'mobile')),
  board_mode text not null default '',
  x_pct numeric(6,2) not null default 50
    constraint leader_ui_pins_x_chk check (x_pct >= 0 and x_pct <= 100),
  y_pct numeric(6,2) not null default 50
    constraint leader_ui_pins_y_chk check (y_pct >= 0 and y_pct <= 100),
  section text not null default '',
  spot text not null default '',
  text text not null default '',
  resolved boolean not null default false,
  created_by text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  resolved_at timestamptz
);

alter table public.leader_ui_pins enable row level security;
revoke all on table public.leader_ui_pins from anon, public, authenticated;
grant select, insert, update, delete on table public.leader_ui_pins to authenticated;

drop policy if exists leader_ui_pins_admin on public.leader_ui_pins;
create policy leader_ui_pins_admin on public.leader_ui_pins for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

grant all on table public.leader_ui_pins to service_role;

notify pgrst, 'reload schema';

-- ---------- migration_v8.sql ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v8 마이그레이션 (2026-12-20)
--   #20 업무 편집·삭제 권한 범위 명확화 (#12626)
--   · 일반 팀원의 can_edit('타인 업무 편집·삭제')를 기본 꺼짐으로 정리
--     — 팀원은 본인 담당 업무만 수정(진행 변경) 가능, 다른 팀원 업무는 읽기 전용
--   · guard_task_owner_scope 트리거로 타인 업무 수정·삭제를 DB에서 한 번 더 차단
--     (RLS tasks_update / tasks_delete 정책 + BEFORE 트리거 이중 가드)
-- =====================================================================
update public.members set can_edit = false where role <> 'admin';

create or replace function public.guard_task_owner_scope()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  -- SQL 편집기·service_role(auth.uid() 없음)은 그대로 통과
  if auth.uid() is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  -- 팀장(활성 admin) 또는 '타인 업무 편집·삭제' 권한을 명시적으로 받은 팀원은 통과
  if public.is_admin() or public.can_edit_board() then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    raise exception '업무를 삭제할 권한이 없습니다. 삭제는 팀장 또는 타인 업무 편집·삭제 권한이 있어야 합니다.' using errcode = '42501';
  end if;
  -- 본인 담당 업무의 수정(진행 변경)만 허용
  if old.assignee = public.my_name() and public.can_write_board() then
    return new;
  end if;
  raise exception '본인 담당 업무만 수정할 수 있습니다. 다른 팀원의 업무는 읽기 전용입니다.' using errcode = '42501';
end $$;

drop trigger if exists trg_tasks_owner_scope on public.tasks;
create trigger trg_tasks_owner_scope before update or delete on public.tasks
  for each row execute function public.guard_task_owner_scope();

revoke all on function public.guard_task_owner_scope() from public, anon;
grant execute on function public.guard_task_owner_scope() to authenticated;

notify pgrst, 'reload schema';

-- ---------- migration_v9.sql ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v9 마이그레이션 (2026-12-20)
--   #21 권한 모델 단순화 (#12626 · #12644 · #12670)
--   · 팀원: 활성 + 업무등록(can_write)이면 본인 담당 업무를 항상 수정(진행 변경) 가능
--   · 업무 삭제 · 다른 팀원 업무 편집/삭제 · 공지·문서 · 메일 규칙 · 주요 알림 쓰기
--     → 팀장(활성 admin = 완재 팀장 계정) 전용 (RLS + 트리거)
--   · 구 '편집·삭제'(can_edit) 토글은 UI에서 제거, DB 컬럼은 레거시로 항상 false 유지
-- =====================================================================

-- 0) 레거시 can_edit 정리 (일반 팀원 항상 false)
update public.members set can_edit = false where role <> 'admin';

-- 1) can_modify_task: 팀장(admin) 또는 본인 담당 업무(can_write) — can_edit 제거
create or replace function public.can_modify_task(p_task_id text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.members m join public.tasks t on t.id = p_task_id
    where m.auth_user_id = auth.uid() and m.status = 'active' and m.can_view
      and (m.role = 'admin' or (m.can_write and t.assignee = m.name))
  )
$$;
revoke all on function public.can_modify_task(text) from public, anon;
grant execute on function public.can_modify_task(text) to authenticated;

-- 2) tasks RLS: 수정 = 팀장 또는 본인 담당 업무(can_write) / 삭제 = 팀장 전용
drop policy if exists tasks_update on public.tasks;
create policy tasks_update on public.tasks for update to authenticated
  using (public.is_admin() or (public.can_write_board() and assignee = public.my_name()))
  with check (public.is_admin() or (public.can_write_board() and assignee = public.my_name()));
drop policy if exists tasks_delete on public.tasks;
create policy tasks_delete on public.tasks for delete to authenticated
  using (public.is_admin());

-- 3) 트리거 가드(이중 방어): 본인 담당 업무 수정만 허용, 삭제·타인 업무 수정은 팀장만
create or replace function public.guard_task_owner_scope()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  -- SQL 편집기·service_role(auth.uid() 없음)은 그대로 통과
  if auth.uid() is null then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if public.is_admin() then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if tg_op = 'DELETE' then
    raise exception '업무 삭제는 팀장만 할 수 있습니다.' using errcode = '42501';
  end if;
  if old.assignee = public.my_name() and public.can_write_board() then
    return new;
  end if;
  raise exception '본인 담당 업무만 수정할 수 있습니다. 다른 팀원의 업무는 읽기 전용입니다.' using errcode = '42501';
end $$;

drop trigger if exists trg_tasks_owner_scope on public.tasks;
create trigger trg_tasks_owner_scope before update or delete on public.tasks
  for each row execute function public.guard_task_owner_scope();

-- 4) task_subtasks RLS: 추가·수정도 담당자(또는 팀장)만 (can_write_board 전체 허용 제거)
drop policy if exists task_subtasks_insert on public.task_subtasks;
create policy task_subtasks_insert on public.task_subtasks for insert to authenticated
  with check (public.can_modify_task(task_id) or public.is_admin());
drop policy if exists task_subtasks_update on public.task_subtasks;
create policy task_subtasks_update on public.task_subtasks for update to authenticated
  using (public.can_modify_task(task_id) or public.is_admin())
  with check (public.can_modify_task(task_id) or public.is_admin());

-- 5) 공지·문서(notices) 쓰기: 팀장 전용
drop policy if exists notices_insert on public.notices;
create policy notices_insert on public.notices for insert to authenticated
  with check (public.is_admin());
drop policy if exists notices_update on public.notices;
create policy notices_update on public.notices for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists notices_delete on public.notices;
create policy notices_delete on public.notices for delete to authenticated
  using (public.is_admin());

-- 6) 메일 규칙(rules) 쓰기: 팀장 전용
drop policy if exists rules_insert on public.rules;
create policy rules_insert on public.rules for insert to authenticated
  with check (public.is_admin());
drop policy if exists rules_update on public.rules;
create policy rules_update on public.rules for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists rules_delete on public.rules;
create policy rules_delete on public.rules for delete to authenticated
  using (public.is_admin());

-- 7) 주요 알림(top_alerts)은 이미 팀장 전용 정책(top_alerts_admin: is_admin()) 유지
--    (필독 고정은 guard_notice_pin 트리거 + notices_update(is_admin) 로 이중 차단)

notify pgrst, 'reload schema';

-- ---------- migration_v10.sql ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v10 마이그레이션 (2026-12-20)
--   #22 📌 화면 메모 일괄 검토(batch review) 수명주기 (#12713)
--   · status ('open' | 'resolved'), version_note 추가 (resolved_at 은 v7 에 이미 있음)
--   · 기존 resolved boolean 과 status 를 BEFORE 트리거로 항상 동기화 (하위 호환)
--   · RLS 정책(leader_ui_pins_admin: is_admin()) 그대로 — 팀장(활성 admin) 전용
-- =====================================================================
alter table public.leader_ui_pins add column if not exists status text not null default 'open';
alter table public.leader_ui_pins add column if not exists version_note text not null default '';

update public.leader_ui_pins
   set status = case when resolved then 'resolved' else 'open' end;

alter table public.leader_ui_pins drop constraint if exists leader_ui_pins_status_chk;
alter table public.leader_ui_pins
  add constraint leader_ui_pins_status_chk check (status in ('open', 'resolved'));

create or replace function public.sync_leader_pin_status()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if new.status not in ('open', 'resolved') then new.status := 'open'; end if;
    new.resolved := (new.status = 'resolved');
    return new;
  end if;
  if new.status is distinct from old.status then
    new.resolved := (new.status = 'resolved');
  elsif new.resolved is distinct from old.resolved then
    new.status := case when new.resolved then 'resolved' else 'open' end;
  end if;
  return new;
end $$;

drop trigger if exists trg_leader_pins_status on public.leader_ui_pins;
create trigger trg_leader_pins_status before insert or update on public.leader_ui_pins
  for each row execute function public.sync_leader_pin_status();

notify pgrst, 'reload schema';


-- =====================================================================
-- v11 (#23 보드 점검 1·2차 보안·UI 개선) — migration_v11.sql 과 동일
-- =====================================================================

-- 1) LUX 소유자 판별 -----------------------------------------------------
create or replace function public.is_lux_owner()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.members m
     where m.auth_user_id = auth.uid()
       and m.status = 'active' and m.can_view and m.role = 'admin'
       and lower(coalesce(m.email, '')) = 'sisi0812@ebsap.co.kr'
  ) and lower(coalesce(auth.jwt() ->> 'email', '')) = 'sisi0812@ebsap.co.kr'
$$;
revoke all on function public.is_lux_owner() from public, anon;
grant execute on function public.is_lux_owner() to authenticated;

-- 평가 한줄평(member_eval_notes): 완재(LUX) 계정 전용
drop policy if exists member_eval_notes_admin on public.member_eval_notes;
create policy member_eval_notes_admin on public.member_eval_notes for all to authenticated
  using (public.is_lux_owner()) with check (public.is_lux_owner());

-- 📌 화면 메모(leader_ui_pins): 완재(LUX) 계정 전용
drop policy if exists leader_ui_pins_admin on public.leader_ui_pins;
create policy leader_ui_pins_admin on public.leader_ui_pins for all to authenticated
  using (public.is_lux_owner()) with check (public.is_lux_owner());

-- 휴가: 타 팀원 행(사유·인수인계 등)은 완재 계정만 조회·관리. 본인 행은 기존처럼 본인 가능
drop policy if exists leaves_select on public.leaves;
create policy leaves_select on public.leaves for select to authenticated
  using (public.is_lux_owner() or member = public.my_name());
drop policy if exists leaves_insert on public.leaves;
create policy leaves_insert on public.leaves for insert to authenticated
  with check (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));
drop policy if exists leaves_update on public.leaves;
create policy leaves_update on public.leaves for update to authenticated
  using (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()))
  with check (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));
drop policy if exists leaves_delete on public.leaves;
create policy leaves_delete on public.leaves for delete to authenticated
  using (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));

-- admin_members(): 팀장(admin)이면 호출 가능하되, 민감 컬럼(연차 증감·메모·메일 수신)은
-- 완재(LUX) 계정에만 실제 값 반환 (다른 admin 계정에는 빈 값)
create or replace function public.admin_members()
returns setof public.members
language sql stable security definer set search_path = public
as $$
  select jsonb_populate_record(
    m,
    case when public.is_lux_owner() then '{}'::jsonb
         else jsonb_build_object('adjust', 0, 'adjust_note', '', 'note', '', 'mail_to', '')
    end
  )
  from public.members m
  where public.is_admin()
  order by m.ord
$$;
revoke all on function public.admin_members() from public, anon;
grant execute on function public.admin_members() to authenticated;

-- 2) 휴가 승인 상태 -------------------------------------------------------
do $$
begin
  if not exists (
    select 1 from information_schema.columns
     where table_schema = 'public' and table_name = 'leaves' and column_name = 'approval_status'
  ) then
    alter table public.leaves add column approval_status text not null default 'pending';
    -- 기존 이력은 승인된 기록으로 보존
    update public.leaves set approval_status = 'approved';
  end if;
end $$;
alter table public.leaves drop constraint if exists leaves_approval_status_chk;
alter table public.leaves add constraint leaves_approval_status_chk
  check (approval_status in ('pending', 'approved', 'rejected'));

create or replace function public.guard_leave_approval()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    -- 일반 팀원이 신청한 휴가는 항상 '확인 대기'
    if not public.is_admin() then new.approval_status := 'pending'; end if;
    if new.approval_status not in ('pending', 'approved', 'rejected') then new.approval_status := 'pending'; end if;
    return new;
  end if;
  if new.approval_status is distinct from old.approval_status then
    if not public.is_admin() then
      raise exception '휴가 승인 상태는 팀장만 바꿀 수 있습니다.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

drop trigger if exists trg_leaves_approval_guard on public.leaves;
create trigger trg_leaves_approval_guard before insert or update on public.leaves
  for each row execute function public.guard_leave_approval();

-- 3) 첫 로그인 임시 비밀번호 변경 강제 -----------------------------------
alter table public.members add column if not exists must_change_password boolean not null default false;
-- 아직 첫 로그인 전인 초대 대기 계정만 강제 변경 대상 (이미 쓰던 활성 계정은 그대로)
update public.members
   set must_change_password = true
 where status = 'invited' and last_seen_at is null and must_change_password = false;

revoke select on table public.members from authenticated;
grant select (name, duty, grade, email, role, can_view, can_write, can_edit, can_assign, status,
              last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id,
              must_change_password)
  on table public.members to authenticated;

create or replace function public.ack_password_change()
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  update public.members set must_change_password = false where auth_user_id = auth.uid();
  return found;
end $$;
revoke all on function public.ack_password_change() from public, anon;
grant execute on function public.ack_password_change() to authenticated;

create or replace function public.admin_mark_temp_password(p_name text)
returns boolean
language plpgsql security definer set search_path = public
as $$
begin
  if not public.is_admin() then
    raise exception '팀장만 할 수 있습니다.' using errcode = '42501';
  end if;
  update public.members set must_change_password = true where name = p_name;
  return found;
end $$;
revoke all on function public.admin_mark_temp_password(text) from public, anon;
grant execute on function public.admin_mark_temp_password(text) to authenticated;
revoke all on function public.admin_mark_temp_password(text) from public;
grant execute on function public.admin_mark_temp_password(text) to service_role;

-- 4) 완료일(completed_at) --------------------------------------------------
alter table public.tasks add column if not exists completed_at text not null default '';
-- 기존 완료 업무 백필: 완료 단계 종료일 → 없으면 수정/생성일
update public.tasks t
   set completed_at = coalesce(
     (select left(nullif(s.end_date, ''), 10) from public.stages s
       where s.task_id = t.id and s.stage = t.stage and coalesce(s.end_date, '') <> '' limit 1),
     left(coalesce(nullif(t.updated, ''), nullif(t.created, ''), to_char(now() at time zone 'Asia/Seoul', 'YYYY-MM-DD')), 10))
 where coalesce(t.completed_at, '') = ''
   and exists (select 1 from public.workflow_stages w where w.idx = t.stage and w.is_done);

create or replace function public.sync_task_completed_at()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_done boolean;
begin
  select coalesce(bool_or(is_done), false) into v_done
    from public.workflow_stages where idx = new.stage;
  if v_done then
    if tg_op = 'INSERT' then
      if coalesce(new.completed_at, '') = '' then
        new.completed_at := to_char(now() at time zone 'Asia/Seoul', 'YYYY-MM-DD');
      end if;
    elsif old.stage is distinct from new.stage or coalesce(new.completed_at, '') = '' then
      new.completed_at := to_char(now() at time zone 'Asia/Seoul', 'YYYY-MM-DD');
    end if;
  else
    new.completed_at := '';
  end if;
  return new;
end $$;

drop trigger if exists trg_tasks_completed_at on public.tasks;
create trigger trg_tasks_completed_at before insert or update on public.tasks
  for each row execute function public.sync_task_completed_at();

-- 5) 공지 읽음 확인(notice_reads) -----------------------------------------
create table if not exists public.notice_reads (
  notice_id text not null references public.notices(id) on delete cascade,
  member text not null,
  read_at timestamptz not null default now(),
  primary key (notice_id, member)
);

alter table public.notice_reads enable row level security;
revoke all on table public.notice_reads from anon, public, authenticated;
grant select, insert, update, delete on table public.notice_reads to authenticated;

drop policy if exists notice_reads_select on public.notice_reads;
create policy notice_reads_select on public.notice_reads for select to authenticated
  using (public.is_active_member());
drop policy if exists notice_reads_insert on public.notice_reads;
create policy notice_reads_insert on public.notice_reads for insert to authenticated
  with check (public.is_active_member() and member = public.my_name());
drop policy if exists notice_reads_update on public.notice_reads;
create policy notice_reads_update on public.notice_reads for update to authenticated
  using (public.is_active_member() and member = public.my_name())
  with check (public.is_active_member() and member = public.my_name());
drop policy if exists notice_reads_delete on public.notice_reads;
create policy notice_reads_delete on public.notice_reads for delete to authenticated
  using (public.is_active_member() and (member = public.my_name() or public.is_admin()));

grant all on table public.notice_reads to service_role;

notify pgrst, 'reload schema';

-- ---------- migration_v12.sql (v12) ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v12 마이그레이션 (2026-12-20)
--   #24 📌 말풍선 화면 메모 11건 일괄 반영 (v12)
--   1) leave_policy_cards — 휴가 규정 · 구분 카드 DB 저장(팀장 추가·수정·삭제,
--      활성 팀원 읽기) + 기존 카드 6개 시드(중복 시 건너뜀)
--   2) leave_slots() — 달력에 휴가 승인 상태(승인/확인 대기/반려)를 함께 표시하도록
--      approval_status 컬럼 추가 (사유·인수인계 등 개인정보는 그대로 비공개)
-- =====================================================================

-- 1) 휴가 규정 · 구분 카드 -----------------------------------------------
create table if not exists public.leave_policy_cards (
  id text primary key,
  ord integer not null default 0,
  title text not null default '',
  subtitle text not null default '',
  chip text not null default '',
  note text not null default '',
  layout text not null default 'list',
  items jsonb not null default '[]'::jsonb,
  clauses jsonb not null default '[]'::jsonb,
  wide boolean not null default false,
  updated_by text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint leave_policy_cards_layout_chk check (layout in ('list', 'units', 'steps', 'table', 'clauses'))
);

alter table public.leave_policy_cards enable row level security;
revoke all on table public.leave_policy_cards from anon, public, authenticated;
grant select, insert, update, delete on table public.leave_policy_cards to authenticated;

drop policy if exists leave_policy_cards_select on public.leave_policy_cards;
create policy leave_policy_cards_select on public.leave_policy_cards for select to authenticated
  using (public.is_active_member());
drop policy if exists leave_policy_cards_insert on public.leave_policy_cards;
create policy leave_policy_cards_insert on public.leave_policy_cards for insert to authenticated
  with check (public.is_admin());
drop policy if exists leave_policy_cards_update on public.leave_policy_cards;
create policy leave_policy_cards_update on public.leave_policy_cards for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists leave_policy_cards_delete on public.leave_policy_cards;
create policy leave_policy_cards_delete on public.leave_policy_cards for delete to authenticated
  using (public.is_admin());

grant all on table public.leave_policy_cards to service_role;

-- 기존 하드코딩 카드 6개 시드 (이미 있는 id는 덮어쓰지 않음)
insert into public.leave_policy_cards (id, ord, title, subtitle, chip, note, layout, items, clauses, wide)
values
  ('pol-types', 1, '⛱️ 휴가 구분 · 사용 단위', '', '', '휴가 신청 구분(연차 · 오전/오후 반차 · 오전/오후 반반차)과 같은 단위입니다. 반차 4시간 · 반반차 2시간.', 'units', '[{"label": "연차", "text": "1일 · 8시간"}, {"label": "오전 반차", "text": "4시간 · 0.5일"}, {"label": "오후 반차", "text": "4시간 · 0.5일"}, {"label": "오전 반반차", "text": "2시간 · 0.25일"}, {"label": "오후 반반차", "text": "2시간 · 0.25일"}, {"label": "대체휴무", "text": "대체오전 · 대체오후 · 대체휴무"}, {"label": "하계", "text": "하계 휴가"}, {"label": "기타휴무", "text": "경조사 · 교육/기타 · 병가 · 배우자 출산휴가"}]'::jsonb, '[]'::jsonb, false),
  ('pol-days', 2, '📅 사용 일수 · 공지 원칙', '', '', '', 'list', '[{"label": "사용 원칙", "text": "휴가 사용 시 업무 공백 최소화 · 업무 대체자 및 관련 자료 인수인계 철저"}, {"label": "공지", "text": "최소 3~7일 전 공지"}, {"label": "사용 일수", "text": "월차 12일 + 여름휴가 4일 (1개월 근무 후 1개 생성)"}, {"label": "여름휴가 4일", "text": "최대 5일 이내 사용(연차 1일 포함) · 1~4월 입사 4일 / 5~7월 입사 2일 / 8월 이후 없음"}, {"label": "집중 사용", "text": "7월~9월 권장 · 업무로 부득이한 경우 당해 연도 내 소진"}, {"label": "기타", "text": "EBS 가정의 날(5월 중, 별도 지정) · EBS 창립 기념일(6/22)"}]'::jsonb, '[]'::jsonb, false),
  ('pol-sick', 3, '🤒 병가 · 배우자 출산휴가 · 기타 휴무', '', '', '', 'list', '[{"label": "병가", "text": "연차를 먼저 모두 소진한 후 사용 · 총 10일(근무일 기준) 초과하지 않는 것이 원칙(10일 이하 유급)"}, {"label": "", "text": "10일 초과분은 무급 · 병가 사용 시 의사진단서 제출 필수"}, {"label": "배우자 출산휴가", "text": "''25년 2월 개정 규정 · 총 20일 내, 분할 사용(1회 최대 5일) — 5일 × 4회 = 20일"}, {"label": "기타 휴무", "text": "EBS 창립기념일(6/22) 1일 · EBS 가정의 날(별도 지정) 1일 · 방송의 날(9/3) 1일"}, {"label": "하계 휴가", "text": "4일(7~9월) · 최대 5일 이내(연차 1일 포함) · 고객사 정책에 따름"}]'::jsonb, '[]'::jsonb, false),
  ('pol-family', 4, '🕊️ 경조휴가', '', '연차 이외에 별도 부여', '', 'table', '{"columns": ["구분", "대상", "휴가일수", "비고"], "rows": [["결혼", "본인", "5일", "Working Day 기준(주말/연휴 미포함)"], ["결혼", "자녀", "2일", "발생일 기준(주말/연휴 포함)"], ["회갑", "조부모 · 부모 · 배우자 부모", "1일", ""], ["조상", "배우자 · 부모 · 배우자 부모 · 승중상", "5일", ""], ["조상", "자녀", "4일", ""], ["조상", "조부모 · 형제자매 · 배우자 형제자매", "3일", ""], ["탈상", "부모 · 배우자 부모", "1일", ""]]}'::jsonb, '[]'::jsonb, true),
  ('pol-steps', 5, '😎 휴가 진행 절차', '', '', '신청서 양식: 공용폴더 \\172.20.150.220\\16. 공용폴더\\02.휴가관리 > (배포용) 휴가.특근신청서 v6.2 — 다운로드 후 개인 로컬PC 관리', 'steps', '[{"label": "신청서 작성", "text": "개인별 휴가/특근 신청서 작성 후 PDF 파일로 변환"}, {"label": "메일 승인", "text": "사이트 매니저 메일 발송 → 승인 → PMO 승인"}, {"label": "업무 공유", "text": "대체 근무자 업무 공유 및 업무 관계자에게 휴가 공유"}, {"label": "휴가공유 작성", "text": "클릭업 디자인팀 `휴가공유` 작성"}]'::jsonb, '[]'::jsonb, true),
  ('pol-overtime', 6, '👀 연장근무 · 대체휴가 사용규정', '', '2025.04.01 시행', '', 'clauses', '[{"label": "신청 단위", "text": "연장근무는 1시간 단위 신청 · 사전 승인 원칙(긴급 시 사후 승인) · 주 52시간 내"}, {"label": "대체휴가 부여", "text": "연장근무 4시간당 0.5일 · 평일 심야 1.5배 · 휴일 주간/야간 1.5배, 심야 2배"}, {"label": "사용 기한", "text": "발생일로부터 6개월 이내(미사용 소멸) · 최대 5일 연속 불가, 정기휴가 합산 월 5일 초과 불가"}, {"label": "이연", "text": "가능하며 이연분 우선 사용 · 다음 해 1분기(3월 31일)까지, 미사용 시 소멸 · 연휴 VPN 대기자 매년 2일"}, {"label": "식권", "text": "휴일 14:00 이후 / 평일·휴일 20:00 이후 근무 시 EBS 식권 지급"}]'::jsonb, '[{"label": "제1조 (목적) · 제2조 (적용 범위)", "text": "프로젝트 수행 중 발생하는 연장근무·대체휴가 사용 기준을 정해 권익 보호와 업무 효율을 높이는 것이 목적입니다. 프로젝트에 참여하는 모든 담당자 중 규정을 인지·승인한 자에게 적용합니다."}, {"label": "제3조 (연장근로 승인 절차)", "text": "사전 승인 원칙 — 개인별 연장근무 Excel 기록 → PDF 신청서 제출 → 사이트매니저 승인 → 최종 문서를 PMO·사이트매니저가 이중 보관. 사이트매니저 부재·긴급 장애 등은 사후 승인. 주 52시간 근무제 내에서 운영하며 초과 근무를 강요·승인할 수 없습니다."}, {"label": "제4조 (연장근무의 기준 및 인정)", "text": "1시간 단위 신청. 평일 주간 06:00~22:00 중 근무시간 제외(8to5 / 9to6 / 10to7), 평일 심야 22:00~06:00, 휴일 주간 06:00~22:00, 휴일 심야 22:00~06:00."}, {"label": "제5조 (대체휴가 부여 및 사용 기준)", "text": "연장근무 4시간당 0.5일 부여 · 평일 심야 1.5배 · 휴일 주간/야간 1.5배, 심야 2배 · 발생일로부터 6개월 이내 사용(미사용 소멸) · 최대 5일 이상 연속 사용 불가, 정기휴가와 합하여 월 5일 초과 불가 · 이연 가능(이연분 우선 사용), 다음 해 1분기(3월 31일)까지 사용하고 미사용 시 소멸 · 연휴 기간 VPN 대기자에게 매년 2일 부여."}, {"label": "제6조 (식권 지급 기준)", "text": "휴일 근무 시 14:00 이후까지, 휴일·평일 근무 시 20:00 이후까지 근무하면 EBS 식권을 지급합니다. 대체식사가 제공된 경우 식권 지급으로 간주합니다."}, {"label": "제7조 (예외 조항) · 제8조 (시행일) · 제9조 (합의 및 서명)", "text": "긴급 업무로 사전 승인 없이 연장근무한 경우 사후 승인 절차로 인정 여부를 정합니다. 특정 상황에서는 PM·사이트매니저 판단으로 예외 조정할 수 있습니다. 본 규정은 2025년 4월 1일부터 시행합니다."}]'::jsonb, true)
on conflict (id) do nothing;

-- 2) leave_slots() — 휴가 승인 상태 포함 -----------------------------------
drop function if exists public.leave_slots();
create function public.leave_slots()
returns table (member text, date text, kind text, approval_status text)
language sql stable security definer set search_path = public
as $$
  select l.member, l.date, l.kind,
         case when l.approval_status in ('pending', 'rejected') then l.approval_status else 'approved' end
    from public.leaves l
   where public.is_active_member()
   order by l.date, l.member
$$;
revoke all on function public.leave_slots() from public, anon, authenticated;
grant execute on function public.leave_slots() to authenticated;

notify pgrst, 'reload schema';


-- ---------- migration_v14.sql (v14) ----------
-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v14 마이그레이션 (2026-12-20)
--   #25 🔒 LUX 보안 잠금(1단계) + 4단계 우선순위 깃발 + 휴가 기본 자동 승인
--   1) LUX 소유자 판별을 변경 불가 auth_user_id 로 고정 (lux_config 1행 · 대시보드 SQL에서만 변경)
--   2) admin_set_permissions RPC 강화 — LUX 계정 보호 · 팀장 역할 부여/회수 LUX 전용 · 감사 로그
--   3) admin_audit_logs 테이블 — LUX(완재) 계정만 읽기, SECURITY DEFINER / service_role 만 쓰기
--   4) 휴가 승인·반려 LUX 전용(RPC·트리거) + 기본 자동 승인 설정 leave_auto_approve (LUX 전용)
--   5) 업무 우선순위(priority) 4단계 값 검증 + 변경 시 task_logs 자동 기록
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) LUX 소유자 고정 설정값 (auth.users.id — 이메일 문자열이 아닌 불변 ID)
--    · 이 행은 Supabase 대시보드(SQL Editor / Table Editor, postgres)에서만
--      바꿀 수 있습니다. authenticated/anon 에는 어떤 권한도 주지 않습니다.
--    · 완재(LUX) 계정의 auth_user_id = 14de07b8-e919-4f33-9410-193909947cc2
-- ---------------------------------------------------------------------
create table if not exists public.lux_config (
  id integer primary key check (id = 1),
  lux_auth_uid uuid not null,
  lux_email text not null default '',
  updated_at timestamptz not null default now()
);
comment on table public.lux_config is
  'v14 LUX(완재) 소유자 전용 잠금 기준값. auth_user_id로 고정하며 Supabase 대시보드 SQL에서만 변경할 수 있습니다.';

revoke all on table public.lux_config from public, anon, authenticated;
grant all on table public.lux_config to service_role;
alter table public.lux_config enable row level security;
-- authenticated/anon 정책 없음 → 직접 조회·수정 불가 (SECURITY DEFINER 함수만 읽음)

insert into public.lux_config (id, lux_auth_uid, lux_email)
select 1, '14de07b8-e919-4f33-9410-193909947cc2'::uuid,
       coalesce((select lower(email) from public.members
                  where auth_user_id = '14de07b8-e919-4f33-9410-193909947cc2'::uuid), '')
where not exists (select 1 from public.lux_config where id = 1);

-- 내부 도우미: 고정된 LUX auth_user_id 반환 (직접 호출 권한 없음)
create or replace function public.lux_auth_uid()
returns uuid
language sql stable security definer set search_path = public
as $$ select lux_auth_uid from public.lux_config where id = 1 $$;
revoke all on function public.lux_auth_uid() from public, anon, authenticated;

-- LUX 소유자 판별 — 이메일이 아니라 auth_user_id(auth.uid())로만 비교
create or replace function public.is_lux_owner()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1
      from public.members m
      join public.lux_config c on c.id = 1
     where m.auth_user_id = auth.uid()
       and m.auth_user_id = c.lux_auth_uid
       and m.status = 'active' and m.can_view and m.role = 'admin'
  )
$$;
revoke all on function public.is_lux_owner() from public, anon;
grant execute on function public.is_lux_owner() to authenticated;

-- ---------------------------------------------------------------------
-- 2) 관리자 작업 감사 로그 (LUX 전용 읽기)
-- ---------------------------------------------------------------------
create table if not exists public.admin_audit_logs (
  id bigserial primary key,
  created_at timestamptz not null default now(),
  actor_name text not null default '',
  actor_auth_uid uuid,
  actor_email text not null default '',
  action text not null,
  target_name text not null default '',
  target_auth_uid uuid,
  detail jsonb not null default '{}'::jsonb
);
create index if not exists admin_audit_logs_created_idx on public.admin_audit_logs(created_at desc);

alter table public.admin_audit_logs enable row level security;
revoke all on table public.admin_audit_logs from public, anon, authenticated;
grant select on table public.admin_audit_logs to authenticated;
grant all on table public.admin_audit_logs to service_role;
grant usage, select on sequence public.admin_audit_logs_id_seq to service_role;

drop policy if exists admin_audit_logs_lux_select on public.admin_audit_logs;
create policy admin_audit_logs_lux_select on public.admin_audit_logs for select to authenticated
  using (public.is_lux_owner());

-- 감사 기록 도우미 (SECURITY DEFINER 전용 · 클라이언트 직접 호출 불가)
create or replace function public.log_admin_audit(
  p_action text,
  p_target_name text default '',
  p_target_auth uuid default null,
  p_detail jsonb default '{}'::jsonb
)
returns void
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.admin_audit_logs(actor_name, actor_auth_uid, actor_email, action, target_name, target_auth_uid, detail)
  values (coalesce(public.my_name(), ''), auth.uid(),
          coalesce(auth.jwt() ->> 'email', ''), p_action,
          coalesce(p_target_name, ''), p_target_auth, coalesce(p_detail, '{}'::jsonb));
end $$;
revoke all on function public.log_admin_audit(text, text, uuid, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 3) admin_set_permissions RPC 강화
--    · 대상이 LUX 계정(auth_user_id)이면 LUX 본인만 변경 가능 (42501)
--    · 팀장 승격(promote) / 팀장 강등(demote) 및 다른 팀장 계정 변경은 LUX만 가능
--    · 모든 변경을 admin_audit_logs 에 기록
-- ---------------------------------------------------------------------
create or replace function public.admin_set_permissions(
  p_name text, p_role text default null, p_can_view boolean default null,
  p_can_write boolean default null, p_can_edit boolean default null, p_can_assign boolean default null
)
returns setof public.members
language plpgsql security definer set search_path = public
as $$
declare
  t public.members;
  v_role text; v_view boolean; v_write boolean; v_edit boolean; v_assign boolean;
  n_admin integer;
  v_lux uuid := public.lux_auth_uid();
  v_is_lux boolean := public.is_lux_owner();
  v_changed boolean := false;
begin
  if not public.is_admin() then raise exception '권한이 없습니다.' using errcode = '42501'; end if;
  select * into t from public.members where name = p_name;
  if not found then raise exception '해당 이름의 구성원이 없습니다.' using errcode = 'P0002'; end if;

  -- (1) 대상이 LUX 계정이면 LUX 본인만
  if t.auth_user_id is not null and t.auth_user_id = v_lux and not v_is_lux then
    raise exception 'LUX(완재) 계정의 권한·역할은 LUX 본인만 변경할 수 있습니다.' using errcode = '42501';
  end if;
  -- (1b) 다른 팀장(admin) 계정의 권한은 LUX만 변경 가능
  if t.role = 'admin' and t.name <> public.my_name() and not v_is_lux then
    raise exception '다른 팀장 계정의 권한은 LUX(완재) 계정만 변경할 수 있습니다.' using errcode = '42501';
  end if;

  v_role := coalesce(nullif(p_role, ''), t.role);
  if v_role not in ('admin', 'member', 'viewer') then raise exception '역할이 올바르지 않습니다.' using errcode = '22023'; end if;
  v_view := coalesce(p_can_view, t.can_view);
  v_write := coalesce(p_can_write, t.can_write);
  v_edit := coalesce(p_can_edit, t.can_edit);
  v_assign := coalesce(p_can_assign, t.can_assign);
  if v_edit and not v_write then raise exception '편집·삭제 권한은 업무등록 권한이 있을 때만 켤 수 있습니다.' using errcode = '22023'; end if;
  if p_name = public.my_name() and (v_role <> 'admin' or not v_view) then
    raise exception '본인(팀장) 계정의 팀장 권한·보기 권한은 해제할 수 없습니다.' using errcode = '22023';
  end if;

  -- (3) 팀장 역할 부여(승격) / 해제(강등)는 LUX만
  if t.role is distinct from v_role and (v_role = 'admin' or t.role = 'admin') and not v_is_lux then
    raise exception '팀장 역할 부여·회수는 LUX(완재) 계정만 할 수 있습니다.' using errcode = '42501';
  end if;

  if t.role = 'admin' and v_role <> 'admin' then
    select count(*) into n_admin from public.members where role = 'admin' and status = 'active';
    if n_admin <= 1 then raise exception '마지막 팀장 계정은 팀장 권한을 해제할 수 없습니다.' using errcode = '22023'; end if;
  end if;

  v_changed := (t.role is distinct from v_role)
          or (t.can_view is distinct from v_view)
          or (t.can_write is distinct from v_write)
          or (t.can_edit is distinct from v_edit)
          or (t.can_assign is distinct from v_assign);

  update public.members
     set role = v_role, can_view = v_view, can_write = v_write, can_edit = v_edit, can_assign = v_assign
   where name = p_name;

  if v_changed then
    perform public.log_admin_audit(
      case when t.role is distinct from v_role then 'role_change' else 'permission_change' end,
      p_name, t.auth_user_id,
      jsonb_build_object(
        'before', jsonb_build_object('role', t.role, 'can_view', t.can_view, 'can_write', t.can_write, 'can_edit', t.can_edit, 'can_assign', t.can_assign),
        'after',  jsonb_build_object('role', v_role, 'can_view', v_view, 'can_write', v_write, 'can_edit', v_edit, 'can_assign', v_assign)
      )
    );
  end if;

  return query select * from public.members where name = p_name;
end $$;
revoke all on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) to authenticated;

-- admin_mark_temp_password: 대상이 LUX 계정이면 LUX 본인만 (임시 비번 플래그 보호)
create or replace function public.admin_mark_temp_password(p_name text)
returns boolean
language plpgsql security definer set search_path = public
as $$
declare t public.members;
begin
  if not public.is_admin() then
    raise exception '팀장만 할 수 있습니다.' using errcode = '42501';
  end if;
  select * into t from public.members where name = p_name;
  if not found then raise exception '해당 이름의 구성원이 없습니다.' using errcode = 'P0002'; end if;
  if t.auth_user_id is not null and t.auth_user_id = public.lux_auth_uid() and not public.is_lux_owner() then
    raise exception 'LUX(완재) 계정은 LUX 본인만 관리할 수 있습니다.' using errcode = '42501';
  end if;
  update public.members set must_change_password = true where name = p_name;
  return found;
end $$;
revoke all on function public.admin_mark_temp_password(text) from public, anon;
grant execute on function public.admin_mark_temp_password(text) to authenticated, service_role;

-- ---------------------------------------------------------------------
-- 4) 휴가 승인·반려 LUX 전용 + 기본 자동 승인 설정(leave_auto_approve)
-- ---------------------------------------------------------------------
-- 기본값: 켜짐(true) — 기존 동작(모든 신청이 자동 승인)과 호환
insert into public.settings (k, v) values ('leave_auto_approve', 'true'::jsonb)
on conflict (k) do nothing;

create or replace function public.leave_auto_approve_on()
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce(
    (select case when v = 'true'::jsonb then true
                 when v = 'false'::jsonb then false
                 else true end
       from public.settings where k = 'leave_auto_approve'), true)
$$;
revoke all on function public.leave_auto_approve_on() from public, anon, authenticated;

-- settings.leave_auto_approve 는 LUX만 바꿀 수 있음 (다른 admin의 직접 UPDATE 차단)
create or replace function public.guard_lux_settings()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  if new.k = 'leave_auto_approve' and auth.uid() is not null and not public.is_lux_owner() then
    raise exception '휴가 자동 승인 설정은 LUX(완재) 계정만 바꿀 수 있습니다.' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists trg_settings_lux_guard on public.settings;
create trigger trg_settings_lux_guard before insert or update on public.settings
  for each row execute function public.guard_lux_settings();

-- LUX 전용 설정 변경 RPC
create or replace function public.admin_set_leave_auto_approve(p_on boolean)
returns boolean
language plpgsql security definer set search_path = public
as $$
declare v_on boolean := coalesce(p_on, true);
begin
  if not public.is_lux_owner() then
    raise exception '휴가 자동 승인 설정은 LUX(완재) 계정만 바꿀 수 있습니다.' using errcode = '42501';
  end if;
  insert into public.settings (k, v) values ('leave_auto_approve', to_jsonb(v_on))
  on conflict (k) do update set v = excluded.v;
  perform public.log_admin_audit('settings_change', '', null,
    jsonb_build_object('key', 'leave_auto_approve', 'value', v_on));
  return v_on;
end $$;
revoke all on function public.admin_set_leave_auto_approve(boolean) from public, anon;
grant execute on function public.admin_set_leave_auto_approve(boolean) to authenticated;

-- 휴가 승인 상태 가드:
--   INSERT  → 설정 leave_auto_approve 가 true 면 'approved', false 면 'pending'
--             (LUX 외에는 제출한 approval_status 를 무시하고 강제로 계산)
--   UPDATE  → approval_status 변경은 LUX(완재)만 가능, 변경 시 감사 로그 기록
create or replace function public.guard_leave_approval()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare v_auto boolean;
begin
  if tg_op = 'INSERT' then
    v_auto := public.leave_auto_approve_on();
    if public.is_lux_owner() then
      -- LUX가 명시적으로 'rejected'/'approved'를 지정한 경우만 존중, 아니면 설정값 적용
      if coalesce(new.approval_status, '') not in ('approved', 'rejected') then
        new.approval_status := case when v_auto then 'approved' else 'pending' end;
      elsif v_auto and new.approval_status <> 'rejected' then
        new.approval_status := 'approved';
      elsif not v_auto and new.approval_status = 'approved' then
        new.approval_status := 'pending';
      end if;
    else
      new.approval_status := case when v_auto then 'approved' else 'pending' end;
    end if;
    if new.approval_status not in ('pending', 'approved', 'rejected') then new.approval_status := 'pending'; end if;
    return new;
  end if;

  if new.approval_status is distinct from old.approval_status then
    if not public.is_lux_owner() then
      raise exception '휴가 승인·반려는 LUX(완재) 계정만 할 수 있습니다.' using errcode = '42501';
    end if;
    perform public.log_admin_audit('leave_approval', old.member, null,
      jsonb_build_object('leave_id', old.id, 'date', old.date, 'kind', old.kind,
                         'from', old.approval_status, 'to', new.approval_status));
  end if;
  return new;
end $$;
drop trigger if exists trg_leaves_approval_guard on public.leaves;
create trigger trg_leaves_approval_guard before insert or update on public.leaves
  for each row execute function public.guard_leave_approval();

-- 휴가 RLS: 승인 상태 변경은 LUX만 가능 (본인 행 UPDATE 정책은 유지하되 트리거가 가드)
drop policy if exists leaves_select on public.leaves;
create policy leaves_select on public.leaves for select to authenticated
  using (public.is_lux_owner() or member = public.my_name());
drop policy if exists leaves_insert on public.leaves;
create policy leaves_insert on public.leaves for insert to authenticated
  with check (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));
drop policy if exists leaves_update on public.leaves;
create policy leaves_update on public.leaves for update to authenticated
  using (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()))
  with check (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));
drop policy if exists leaves_delete on public.leaves;
create policy leaves_delete on public.leaves for delete to authenticated
  using (public.is_lux_owner() or (public.can_write_board() and member = public.my_name()));

-- ---------------------------------------------------------------------
-- 5) 업무 우선순위 4단계 (urgent/긴급 · high/높음 · normal/보통 · low/낮음)
-- ---------------------------------------------------------------------
update public.tasks set priority = 'normal' where priority is null or priority not in ('urgent', 'high', 'normal', 'low');
alter table public.tasks drop constraint if exists tasks_priority_chk;
alter table public.tasks add constraint tasks_priority_chk
  check (priority in ('urgent', 'high', 'normal', 'low'));

-- 활동 기록 트리거에 우선순위 변경 기록 추가
create or replace function public.log_task_change()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_actor text;
  v_labels text[] := array['할 일','시안','검토','수정','완료'];
  v_tags text;
  v_oldp text;
  v_newp text;
begin
  if auth.uid() is not null then
    select name into v_actor from public.members where auth_user_id = auth.uid();
  end if;
  v_actor := coalesce(v_actor, '시스템');

  if tg_op = 'INSERT' then
    insert into public.task_logs(task_id, actor, action, detail)
    values (new.id, v_actor, 'create', '업무를 만들었습니다');
    return new;
  elsif tg_op = 'UPDATE' then
    if new.stage is distinct from old.stage then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'stage',
        '단계 이동: ' || coalesce(v_labels[old.stage + 1], old.stage::text) || ' → ' || coalesce(v_labels[new.stage + 1], new.stage::text));
    end if;
    if new.title is distinct from old.title then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'title', '업무명 변경: ' || left(old.title, 80) || ' → ' || left(new.title, 80));
    end if;
    if new.assignee is distinct from old.assignee then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'assignee',
        '담당자 변경: ' || coalesce(nullif(old.assignee, ''), '미지정') || ' → ' || coalesce(nullif(new.assignee, ''), '미지정'));
    end if;
    if new.draft_start_date is distinct from old.draft_start_date then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '시안 시작일 변경: ' || coalesce(nullif(old.draft_start_date, ''), '미정') || ' → ' || coalesce(nullif(new.draft_start_date, ''), '미정'));
    end if;
    if new.due is distinct from old.due then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'date',
        '완료 예정일 변경: ' || coalesce(nullif(old.due, ''), '미정') || ' → ' || coalesce(nullif(new.due, ''), '미정'));
    end if;
    if new.site is distinct from old.site then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'site', '사이트 변경: ' || old.site || ' → ' || new.site);
    end if;
    if new.category is distinct from old.category then
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'category', '갈래 변경: ' || old.category || ' → ' || new.category);
    end if;
    if new.tags is distinct from old.tags then
      select string_agg(label, ', ' order by label) into v_tags
        from public.name_tags where id = any(coalesce(new.tags, '{}'::text[]));
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'tags', '태그 변경: ' || coalesce(nullif(v_tags, ''), '없음'));
    end if;
    if new.priority is distinct from old.priority then
      v_oldp := case old.priority when 'urgent' then '긴급' when 'high' then '높음' when 'low' then '낮음' else '보통' end;
      v_newp := case new.priority when 'urgent' then '긴급' when 'high' then '높음' when 'low' then '낮음' else '보통' end;
      insert into public.task_logs(task_id, actor, action, detail)
      values (new.id, v_actor, 'priority', '우선순위 변경: ' || v_oldp || ' → ' || v_newp);
    end if;
    return new;
  end if;
  return null;
end $$;

drop trigger if exists trg_tasks_log on public.tasks;
create trigger trg_tasks_log after insert or update on public.tasks
  for each row execute function public.log_task_change();

notify pgrst, 'reload schema';
