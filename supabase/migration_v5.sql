-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v5 마이그레이션 (2026-12-20)
--   #v5 전면 개편
--   1) 세부 권한: 업무배정(can_assign) 컬럼 + can_assign_board() + 배정 가드 트리거
--   2) 팀장 전용 권한 저장 RPC(admin_set_permissions) — can_assign 포함
--   3) 진행 단계 5단계 개편: 할 일 > 시안 > 컨펌수정 > 후속작업 > 완료
--      (기존 검토(2)·수정(3) 업무는 컨펌수정(2)으로 합치고 단계 이력 행도 병합)
--   4) 메뉴·기능 표시 설정 기본값(settings.ui_config)
--   5) 테스트팀원 화면 확인용 샘플 업무 4건·하위업무·휴가 1건 추가
--   기존 업무/휴가/구성원 데이터 보존 · service_role 권한 유지
-- =====================================================================

-- 1) 업무배정 권한 컬럼 --------------------------------------------------
alter table public.members add column if not exists can_assign boolean not null default false;
update public.members set can_assign = true where role = 'admin' and can_assign = false;

-- 2) 구성원 권한 필드 보호 트리거에 can_assign 추가 ------------------------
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

-- 3) 업무배정 권한 도우미 + 배정 가드 트리거 ------------------------------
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
  -- SQL 편집기·service_role(auth.uid() 없음)은 그대로 통과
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

-- 4) 팀장 전용 권한 저장 RPC (보기·업무등록·업무배정·편집삭제·역할) ----------
create or replace function public.admin_set_permissions(
  p_name text,
  p_role text default null,
  p_can_view boolean default null,
  p_can_write boolean default null,
  p_can_edit boolean default null,
  p_can_assign boolean default null
)
returns setof public.members
language plpgsql security definer set search_path = public
as $$
declare
  t public.members;
  v_role text;
  v_view boolean;
  v_write boolean;
  v_edit boolean;
  v_assign boolean;
  n_admin integer;
begin
  if not public.is_admin() then
    raise exception '권한이 없습니다.' using errcode = '42501';
  end if;
  select * into t from public.members where name = p_name;
  if not found then
    raise exception '해당 이름의 구성원이 없습니다.' using errcode = 'P0002';
  end if;
  v_role := coalesce(nullif(p_role, ''), t.role);
  if v_role not in ('admin', 'member', 'viewer') then
    raise exception '역할이 올바르지 않습니다.' using errcode = '22023';
  end if;
  v_view := coalesce(p_can_view, t.can_view);
  v_write := coalesce(p_can_write, t.can_write);
  v_edit := coalesce(p_can_edit, t.can_edit);
  v_assign := coalesce(p_can_assign, t.can_assign);
  if v_edit and not v_write then
    raise exception '''편집·삭제'' 권한은 업무등록 권한이 있을 때만 켤 수 있습니다.' using errcode = '22023';
  end if;
  if p_name = public.my_name() and (v_role <> 'admin' or not v_view) then
    raise exception '본인(팀장) 계정의 팀장 권한·보기 권한은 해제할 수 없습니다.' using errcode = '22023';
  end if;
  if t.role = 'admin' and v_role <> 'admin' then
    select count(*) into n_admin from public.members where role = 'admin' and status = 'active';
    if n_admin <= 1 then
      raise exception '마지막 팀장 계정은 팀장 권한을 해제할 수 없습니다.' using errcode = '22023';
    end if;
  end if;
  update public.members
     set role = v_role, can_view = v_view, can_write = v_write, can_edit = v_edit, can_assign = v_assign
   where name = p_name;
  return query select * from public.members where name = p_name;
end $$;
revoke all on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) from public, anon;
grant execute on function public.admin_set_permissions(text, text, boolean, boolean, boolean, boolean) to authenticated;

-- 5) 비관리자 컬럼 최소 권한에 can_assign 추가 -----------------------------
revoke select on table public.members from authenticated;
grant select (name, duty, grade, email, role, can_view, can_write, can_edit, can_assign, status,
              last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id)
  on table public.members to authenticated;

-- 6) 진행 단계 5단계 개편: 할 일 > 시안 > 컨펌수정 > 후속작업 > 완료 --------
update public.workflow_stages set name = '할 일', sub = '요청·대기', color = '#7C7896', is_done = false, ord = 0 where idx = 0;
update public.workflow_stages set name = '시안', sub = '시안·제작중', color = '#C25E00', is_done = false, ord = 1 where idx = 1;
update public.workflow_stages set name = '컨펌수정', sub = '검수·컨펌·수정', color = '#6243E8', is_done = false, ord = 2 where idx = 2;
update public.workflow_stages set name = '후속작업', sub = '후속·마무리', color = '#D93848', is_done = false, ord = 3 where idx = 3;
update public.workflow_stages set name = '완료', sub = '완료', color = '#15803D', is_done = true, ord = 4 where idx = 4;

-- 기존 검토(2)·수정(3) 업무 → 컨펌수정(2)으로 합치고 단계 이력 행 병합 ------
do $$
declare r record;
begin
  for r in select t.id from public.tasks t where t.stage = 3 loop
    -- 두 행(2, 3)이 모두 있으면 3단계 이력을 2단계 행에 합침
    update public.stages s2
       set start_date = least(s2.start_date, s3.start_date),
           end_date = coalesce(s2.end_date, s3.end_date),
           issue = (coalesce(s2.issue, false) or coalesce(s3.issue, false)),
           note = coalesce(nullif(concat_ws(' / ', nullif(s2.note, ''), nullif(s3.note, '')), ''), '')
      from public.stages s3
     where s3.task_id = r.id and s3.stage = 3 and s2.task_id = r.id and s2.stage = 2;
    delete from public.stages where task_id = r.id and stage = 3;
    -- 2단계 행이 없었던 업무는 3단계 행을 2단계로 이동
    update public.stages set stage = 2 where task_id = r.id and stage = 3;
    update public.tasks set stage = 2 where id = r.id and stage = 3;
  end loop;
end $$;

-- 7) 메뉴·기능 표시 설정 기본값 -------------------------------------------
insert into public.settings (k, v) values (
  'ui_config',
  '{"tabs":{"dashboard":true,"board":true,"leave":true,"notice":true},"features":{"briefing":true,"alerts":true,"stage_dist":true,"leave_mail":true}}'::jsonb
) on conflict (k) do nothing;

-- 8) 테스트팀원 화면 확인용 샘플 업무·하위업무·휴가 -------------------------
insert into public.tasks (id, title, site, category, assignee, stage, priority, created, due, source, updated, ord, draft_start_date, tags, request_dept, revision_round, task_type, hold, delay_kind, delay_reason) values
  ('test-t1-20261220', '[테스트] 고교 1월 프로모션 배너 시안', '고교', 'promo', '테스트팀원', 0, 'normal', '2026-12-19', '2026-12-24', 'board', '2026-12-20', 44, '', '{}', '고교부', 0, '이벤트', false, '', ''),
  ('test-t2-20261220', '[테스트] 영어 강좌 상세페이지 화면 시안', '영어', 'ui', '테스트팀원', 1, 'normal', '2026-12-17', '2026-12-23', 'board', '2026-12-20', 45, '2026-12-18', '{}', '영어부', 0, '강좌', false, '', ''),
  ('test-t3-20261220', '[테스트] 단추 12월 이벤트 배너 컨펌 수정', '단추', 'promo', '테스트팀원', 2, 'normal', '2026-12-12', '2026-12-22', 'board', '2026-12-20', 46, '2026-12-15', '{}', '운영팀', 1, '단독 배너', false, '', ''),
  ('test-t4-20261220', '[테스트] 이솦 겨울 출석체크 배너 완료', '이솦', 'promo', '테스트팀원', 4, 'normal', '2026-12-08', '2026-12-17', 'board', '2026-12-17', 47, '2026-12-10', '{}', '운영팀', 0, '단독 배너', false, '', '')
on conflict (id) do nothing;

insert into public.stages (task_id, stage, start_date, end_date, issue, note) values
  ('test-t1-20261220', 0, '2026-12-19', null, false, ''),
  ('test-t1-20261220', 1, null, null, false, ''),
  ('test-t1-20261220', 2, null, null, false, ''),
  ('test-t1-20261220', 3, null, null, false, ''),
  ('test-t1-20261220', 4, null, null, false, ''),
  ('test-t2-20261220', 0, '2026-12-17', '2026-12-18', false, ''),
  ('test-t2-20261220', 1, '2026-12-18', null, false, ''),
  ('test-t2-20261220', 2, null, null, false, ''),
  ('test-t2-20261220', 3, null, null, false, ''),
  ('test-t2-20261220', 4, null, null, false, ''),
  ('test-t3-20261220', 0, '2026-12-12', '2026-12-13', false, ''),
  ('test-t3-20261220', 1, '2026-12-13', '2026-12-14', false, ''),
  ('test-t3-20261220', 2, '2026-12-15', null, false, '컨펌 회신 대기'),
  ('test-t3-20261220', 3, null, null, false, ''),
  ('test-t3-20261220', 4, null, null, false, ''),
  ('test-t4-20261220', 0, '2026-12-08', '2026-12-09', false, ''),
  ('test-t4-20261220', 1, '2026-12-09', '2026-12-12', false, ''),
  ('test-t4-20261220', 2, '2026-12-12', '2026-12-14', false, ''),
  ('test-t4-20261220', 3, '2026-12-14', '2026-12-16', false, ''),
  ('test-t4-20261220', 4, '2026-12-16', '2026-12-17', false, '')
on conflict (task_id, stage) do nothing;

insert into public.task_subtasks (id, task_id, title, done, ord, created_by) values
  ('s-test-t1-1', 'test-t1-20261220', 'PC 시안', false, 1, '테스트팀원'),
  ('s-test-t1-2', 'test-t1-20261220', '모바일 화면 작업', false, 2, '테스트팀원'),
  ('s-test-t1-3', 'test-t1-20261220', '배너 작업', false, 3, '테스트팀원'),
  ('s-test-t2-1', 'test-t2-20261220', '상세 상단 시각', true, 1, '테스트팀원'),
  ('s-test-t2-2', 'test-t2-20261220', '커리큘럼 영역', false, 2, '테스트팀원'),
  ('s-test-t3-1', 'test-t3-20261220', '문구 수정 반영', true, 1, '테스트팀원'),
  ('s-test-t3-2', 'test-t3-20261220', '최종 시안 정리', false, 2, '테스트팀원')
on conflict (id) do nothing;

insert into public.leaves (id, member, date, kind, hours, reason, handover, created, source) values
  ('test-lv-20261229', '테스트팀원', '2026-12-29', 'half_pm', 4, '개인사유', '원경', '2026-12-20', 'board')
on conflict (id) do nothing;

-- 9) service_role 권한 유지 + 스키마 캐시 갱신 -----------------------------
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;

notify pgrst, 'reload schema';
