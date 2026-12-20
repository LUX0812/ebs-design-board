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
