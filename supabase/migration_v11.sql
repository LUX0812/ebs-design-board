-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v11 마이그레이션 (2026-12-20)
--   #23 보드 점검 1·2차 보안·UI 개선
--   1) is_lux_owner(): 평가 한줄평·📌 화면 메모·타 팀원 휴가 사유는 완재(LUX) 계정 전용
--      → role='admin' 으로 승격된 다른 계정에도 노출되지 않음
--   2) leaves.approval_status ('pending'|'approved'|'rejected') + 승인 가드 트리거
--   3) members.must_change_password + ack_password_change() / admin_mark_temp_password()
--   4) tasks.completed_at + 동기화 트리거 (완료 카드에 실제 완료일 표시)
--   5) notice_reads — 필독 공지 '확인했어요' 읽음 확인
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
