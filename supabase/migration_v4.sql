-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v4 마이그레이션 (2026-12-20)
--   #12017 휴가 개인정보 보호(RLS + UI) & 메뉴별 개인정보 점검
--   · leaves SELECT: 팀장(admin) 또는 본인 행만
--   · leaves INSERT/UPDATE/DELETE: 팀장 또는 본인(can_write)
--   · leave_slots(): 일정 확인용 최소 정보(이름·날짜·구분만) SECURITY DEFINER RPC
--   · my_leave_total(): 본인 총 연차(기준+개인 증감) SECURITY DEFINER RPC
--   · members: 비관리자에게는 민감 컬럼(adjust·adjust_note·note·mail_to) 차단,
--              admin_members() RPC로 팀장만 전체 조회
--   · 기존 데이터 변경 없음 · service_role(Edge Function) 권한 유지
-- =====================================================================

-- 1) 휴가(leaves) RLS: 본인 또는 팀장만 ---------------------------------
alter table public.leaves enable row level security;
drop policy if exists leaves_select on public.leaves;
drop policy if exists leaves_insert on public.leaves;
drop policy if exists leaves_update on public.leaves;
drop policy if exists leaves_delete on public.leaves;

create policy leaves_select on public.leaves for select to authenticated
  using (public.is_admin() or member = public.my_name());

create policy leaves_insert on public.leaves for insert to authenticated
  with check (public.is_admin() or (public.can_write_board() and member = public.my_name()));

create policy leaves_update on public.leaves for update to authenticated
  using (public.is_admin() or (public.can_write_board() and member = public.my_name()))
  with check (public.is_admin() or (public.can_write_board() and member = public.my_name()));

create policy leaves_delete on public.leaves for delete to authenticated
  using (public.is_admin() or (public.can_write_board() and member = public.my_name()));

-- 2) 일정 확인용 최소 휴가 정보(이름·날짜·구분만; 사유·인수인계·시간·id 없음) ----
create or replace function public.leave_slots()
returns table (member text, date text, kind text)
language sql stable security definer set search_path = public
as $$
  select l.member, l.date, l.kind
    from public.leaves l
   where public.is_active_member()
   order by l.date, l.member
$$;

-- 3) 본인 총 연차(기본 연차 + 개인 증감) — 비관리자도 본인 몫만 -----------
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

-- 4) 팀장 전용 전체 구성원 조회 RPC(민감 컬럼 포함) — 비관리자는 0행 --------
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

-- 5) members 컬럼 최소 권한: 비관리자는 adjust·adjust_note·note·mail_to를 REST로 읽을 수 없음
--    (팀장은 admin_members() RPC로 전체 컬럼 조회)
revoke select on table public.members from authenticated;
grant select (name, duty, grade, email, role, can_view, can_write, can_edit, status,
              last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id)
  on table public.members to authenticated;

-- 6) service_role(Edge Function) 권한 유지 ------------------------------
grant all on all tables in schema public to service_role;
grant all on all sequences in schema public to service_role;
grant all on all functions in schema public to service_role;

notify pgrst, 'reload schema';
