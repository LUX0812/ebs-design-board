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
