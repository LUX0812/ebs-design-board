-- =====================================================================
-- EBS 공교육디자인팀 공유 보드 — Supabase v12 마이그레이션 (2026-12-20)
--   #24 📌 말풍선 화면 메모 11건 일괄 반영 (v12)
--   1) leave_policy_cards — 휴가 규정 · 구분 카드 DB 저장(팀장 추가·수정·삭제,
--      활성 팀원 읽기) + 기존 카드 6개 시드(중복 시 건너뜀)
--   2) leave_slots() — 달력에 휴가 승인 상태(승인/확인 대기/반려)를 함께 표시하도록
--      approval_status 컬럼 추가 (사유·인수인계 등 개인정보는 그대로 비공개)
-- =====================================================================

-- 1) 휴가 규정 · 구분 카드 -----------------------------------------------
create table if not exists public.leave_policy_cards (
  id text primary key,
  ord integer not null default 0,
  title text not null default '',
  subtitle text not null default '',
  chip text not null default '',
  note text not null default '',
  layout text not null default 'list',
  items jsonb not null default '[]'::jsonb,
  clauses jsonb not null default '[]'::jsonb,
  wide boolean not null default false,
  updated_by text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint leave_policy_cards_layout_chk check (layout in ('list', 'units', 'steps', 'table', 'clauses'))
);

alter table public.leave_policy_cards enable row level security;
revoke all on table public.leave_policy_cards from anon, public, authenticated;
grant select, insert, update, delete on table public.leave_policy_cards to authenticated;

drop policy if exists leave_policy_cards_select on public.leave_policy_cards;
create policy leave_policy_cards_select on public.leave_policy_cards for select to authenticated
  using (public.is_active_member());
drop policy if exists leave_policy_cards_insert on public.leave_policy_cards;
create policy leave_policy_cards_insert on public.leave_policy_cards for insert to authenticated
  with check (public.is_admin());
drop policy if exists leave_policy_cards_update on public.leave_policy_cards;
create policy leave_policy_cards_update on public.leave_policy_cards for update to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists leave_policy_cards_delete on public.leave_policy_cards;
create policy leave_policy_cards_delete on public.leave_policy_cards for delete to authenticated
  using (public.is_admin());

grant all on table public.leave_policy_cards to service_role;

-- 기존 하드코딩 카드 6개 시드 (이미 있는 id는 덮어쓰지 않음)
insert into public.leave_policy_cards (id, ord, title, subtitle, chip, note, layout, items, clauses, wide)
values
  ('pol-types', 1, '⛱️ 휴가 구분 · 사용 단위', '', '', '휴가 신청 구분(연차 · 오전/오후 반차 · 오전/오후 반반차)과 같은 단위입니다. 반차 4시간 · 반반차 2시간.', 'units', '[{"label": "연차", "text": "1일 · 8시간"}, {"label": "오전 반차", "text": "4시간 · 0.5일"}, {"label": "오후 반차", "text": "4시간 · 0.5일"}, {"label": "오전 반반차", "text": "2시간 · 0.25일"}, {"label": "오후 반반차", "text": "2시간 · 0.25일"}, {"label": "대체휴무", "text": "대체오전 · 대체오후 · 대체휴무"}, {"label": "하계", "text": "하계 휴가"}, {"label": "기타휴무", "text": "경조사 · 교육/기타 · 병가 · 배우자 출산휴가"}]'::jsonb, '[]'::jsonb, false),
  ('pol-days', 2, '📅 사용 일수 · 공지 원칙', '', '', '', 'list', '[{"label": "사용 원칙", "text": "휴가 사용 시 업무 공백 최소화 · 업무 대체자 및 관련 자료 인수인계 철저"}, {"label": "공지", "text": "최소 3~7일 전 공지"}, {"label": "사용 일수", "text": "월차 12일 + 여름휴가 4일 (1개월 근무 후 1개 생성)"}, {"label": "여름휴가 4일", "text": "최대 5일 이내 사용(연차 1일 포함) · 1~4월 입사 4일 / 5~7월 입사 2일 / 8월 이후 없음"}, {"label": "집중 사용", "text": "7월~9월 권장 · 업무로 부득이한 경우 당해 연도 내 소진"}, {"label": "기타", "text": "EBS 가정의 날(5월 중, 별도 지정) · EBS 창립 기념일(6/22)"}]'::jsonb, '[]'::jsonb, false),
  ('pol-sick', 3, '🤒 병가 · 배우자 출산휴가 · 기타 휴무', '', '', '', 'list', '[{"label": "병가", "text": "연차를 먼저 모두 소진한 후 사용 · 총 10일(근무일 기준) 초과하지 않는 것이 원칙(10일 이하 유급)"}, {"label": "", "text": "10일 초과분은 무급 · 병가 사용 시 의사진단서 제출 필수"}, {"label": "배우자 출산휴가", "text": "''25년 2월 개정 규정 · 총 20일 내, 분할 사용(1회 최대 5일) — 5일 × 4회 = 20일"}, {"label": "기타 휴무", "text": "EBS 창립기념일(6/22) 1일 · EBS 가정의 날(별도 지정) 1일 · 방송의 날(9/3) 1일"}, {"label": "하계 휴가", "text": "4일(7~9월) · 최대 5일 이내(연차 1일 포함) · 고객사 정책에 따름"}]'::jsonb, '[]'::jsonb, false),
  ('pol-family', 4, '🕊️ 경조휴가', '', '연차 이외에 별도 부여', '', 'table', '{"columns": ["구분", "대상", "휴가일수", "비고"], "rows": [["결혼", "본인", "5일", "Working Day 기준(주말/연휴 미포함)"], ["결혼", "자녀", "2일", "발생일 기준(주말/연휴 포함)"], ["회갑", "조부모 · 부모 · 배우자 부모", "1일", ""], ["조상", "배우자 · 부모 · 배우자 부모 · 승중상", "5일", ""], ["조상", "자녀", "4일", ""], ["조상", "조부모 · 형제자매 · 배우자 형제자매", "3일", ""], ["탈상", "부모 · 배우자 부모", "1일", ""]]}'::jsonb, '[]'::jsonb, true),
  ('pol-steps', 5, '😎 휴가 진행 절차', '', '', '신청서 양식: 공용폴더 \\172.20.150.220\\16. 공용폴더\\02.휴가관리 > (배포용) 휴가.특근신청서 v6.2 — 다운로드 후 개인 로컬PC 관리', 'steps', '[{"label": "신청서 작성", "text": "개인별 휴가/특근 신청서 작성 후 PDF 파일로 변환"}, {"label": "메일 승인", "text": "사이트 매니저 메일 발송 → 승인 → PMO 승인"}, {"label": "업무 공유", "text": "대체 근무자 업무 공유 및 업무 관계자에게 휴가 공유"}, {"label": "휴가공유 작성", "text": "클릭업 디자인팀 `휴가공유` 작성"}]'::jsonb, '[]'::jsonb, true),
  ('pol-overtime', 6, '👀 연장근무 · 대체휴가 사용규정', '', '2025.04.01 시행', '', 'clauses', '[{"label": "신청 단위", "text": "연장근무는 1시간 단위 신청 · 사전 승인 원칙(긴급 시 사후 승인) · 주 52시간 내"}, {"label": "대체휴가 부여", "text": "연장근무 4시간당 0.5일 · 평일 심야 1.5배 · 휴일 주간/야간 1.5배, 심야 2배"}, {"label": "사용 기한", "text": "발생일로부터 6개월 이내(미사용 소멸) · 최대 5일 연속 불가, 정기휴가 합산 월 5일 초과 불가"}, {"label": "이연", "text": "가능하며 이연분 우선 사용 · 다음 해 1분기(3월 31일)까지, 미사용 시 소멸 · 연휴 VPN 대기자 매년 2일"}, {"label": "식권", "text": "휴일 14:00 이후 / 평일·휴일 20:00 이후 근무 시 EBS 식권 지급"}]'::jsonb, '[{"label": "제1조 (목적) · 제2조 (적용 범위)", "text": "프로젝트 수행 중 발생하는 연장근무·대체휴가 사용 기준을 정해 권익 보호와 업무 효율을 높이는 것이 목적입니다. 프로젝트에 참여하는 모든 담당자 중 규정을 인지·승인한 자에게 적용합니다."}, {"label": "제3조 (연장근로 승인 절차)", "text": "사전 승인 원칙 — 개인별 연장근무 Excel 기록 → PDF 신청서 제출 → 사이트매니저 승인 → 최종 문서를 PMO·사이트매니저가 이중 보관. 사이트매니저 부재·긴급 장애 등은 사후 승인. 주 52시간 근무제 내에서 운영하며 초과 근무를 강요·승인할 수 없습니다."}, {"label": "제4조 (연장근무의 기준 및 인정)", "text": "1시간 단위 신청. 평일 주간 06:00~22:00 중 근무시간 제외(8to5 / 9to6 / 10to7), 평일 심야 22:00~06:00, 휴일 주간 06:00~22:00, 휴일 심야 22:00~06:00."}, {"label": "제5조 (대체휴가 부여 및 사용 기준)", "text": "연장근무 4시간당 0.5일 부여 · 평일 심야 1.5배 · 휴일 주간/야간 1.5배, 심야 2배 · 발생일로부터 6개월 이내 사용(미사용 소멸) · 최대 5일 이상 연속 사용 불가, 정기휴가와 합하여 월 5일 초과 불가 · 이연 가능(이연분 우선 사용), 다음 해 1분기(3월 31일)까지 사용하고 미사용 시 소멸 · 연휴 기간 VPN 대기자에게 매년 2일 부여."}, {"label": "제6조 (식권 지급 기준)", "text": "휴일 근무 시 14:00 이후까지, 휴일·평일 근무 시 20:00 이후까지 근무하면 EBS 식권을 지급합니다. 대체식사가 제공된 경우 식권 지급으로 간주합니다."}, {"label": "제7조 (예외 조항) · 제8조 (시행일) · 제9조 (합의 및 서명)", "text": "긴급 업무로 사전 승인 없이 연장근무한 경우 사후 승인 절차로 인정 여부를 정합니다. 특정 상황에서는 PM·사이트매니저 판단으로 예외 조정할 수 있습니다. 본 규정은 2025년 4월 1일부터 시행합니다."}]'::jsonb, true)
on conflict (id) do nothing;

-- 2) leave_slots() — 휴가 승인 상태 포함 -----------------------------------
drop function if exists public.leave_slots();
create function public.leave_slots()
returns table (member text, date text, kind text, approval_status text)
language sql stable security definer set search_path = public
as $$
  select l.member, l.date, l.kind,
         case when l.approval_status in ('pending', 'rejected') then l.approval_status else 'approved' end
    from public.leaves l
   where public.is_active_member()
   order by l.date, l.member
$$;
revoke all on function public.leave_slots() from public, anon, authenticated;
grant execute on function public.leave_slots() to authenticated;

notify pgrst, 'reload schema';
