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
