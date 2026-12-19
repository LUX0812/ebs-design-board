-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v3 마이그레이션 (2026-12-20)
--   · 3단계: 편집 가능한 진행단계 · 하위업무(체크리스트)/업무성격 템플릿
--            · 요청 부서/수정 회차 · 보류(일정 멈춤)/딜레이 사유 · 타임라인 말머리
--   · 기존 데이터(members/tasks/stages/leaves/notices/rules/settings/meta 등) 변경 없음
--   · 팀장 전용 평가 데이터 없음 · service_role 키는 저장소에 넣지 않음
-- =====================================================================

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

-- 7) service_role(Edge Function 전용) 권한: 새 테이블·함수 포함 전체 ----------
grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;

notify pgrst, 'reload schema';
