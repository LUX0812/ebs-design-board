-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v6 마이그레이션 (2026-12-20)
--   #18 팀장 전용 "기본 업무 진행 성적표 & 한줄평" — 평가 한줄평 저장 테이블
--   · member_eval_notes: 팀원별 한 줄 평가 메모 (평가 점수·비중 아님)
--   · RLS: 팀장(활성 admin)만 SELECT/INSERT/UPDATE/DELETE 가능
--     (일반 팀원·미리보기는 조회 0행, 쓰기 불가)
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
