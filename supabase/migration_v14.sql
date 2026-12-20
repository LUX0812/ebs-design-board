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
