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
