# EBS 공교육디자인팀 공유 보드 — 웹 버전 (v4)

EBS 공교육디자인팀의 업무·일정·휴가 공유 보드를 **GitHub Pages + Supabase**로 옮긴 웹버전입니다.
팀원은 각자에게 발급된 **개인 이메일 + 비밀번호**로 로그인하고, 팀장은 `[팀구성원]` 탭에서
팀원 초대·역할·권한·차단·비밀번호 초기화를 직접 관리합니다.

- 사이트: https://lux0812.github.io/ebs-design-board/
- Supabase 프로젝트: `ebs-design-board` (org `LUX0812's Org`, Free, 리전 `ap-northeast-2` 서울, project ref `bmhorfasedigfblawbez`)
- Edge Function: `admin-members` (팀장 전용 구성원 관리)

## 파일 구성

| 파일 | 설명 |
| --- | --- |
| `index.html` | 화면 전체(단일 파일). Supabase JS SDK 직접 연동 + 개인 로그인 + itfree 스타일 테마 |
| `supabase/schema.sql` | 전체 스키마(v3 포함: 테이블·함수·트리거·RLS·Storage 정책). 새 프로젝트에 1회 실행 |
| `supabase/migration_v3.sql` | v2 → v3 증분 마이그레이션(진행단계·하위업무·템플릿·요청부서/수정회차·보류/딜레이·타임라인 말머리) |
| `supabase/migration_v4.sql` | v3 → v4 증분 마이그레이션(휴가 개인정보 RLS·leave_slots RPC·members 컬럼 최소 권한) |
| `supabase/functions/admin-members/index.ts` | 팀장(활성 admin) JWT를 검증하는 Edge Function: invite / set_status / reset_password / update_permissions / update_member |

## 로그인 · 권한 구조

- **로그인**: Supabase Auth 이메일 + 비밀번호 (`members.email`). 공개 회원가입(Allow new users to sign up)은 **꺼져** 있습니다.
- **역할(role)**: `admin`(팀장) / `member`(팀원) / `viewer`(열람)
- **권한 토글**: `can_view`(보기) · `can_write`(쓰기: 업무 등록·코멘트·본인 휴가·본인 담당 업무 수정) · `can_edit`(편집·삭제: 전체 업무 수정·삭제, 공지·메일 규칙)
- **계정 상태(status)**: `active`(활성) / `invited`(초대 대기 — 첫 로그인 시 자동 활성) / `disabled`(차단 — Auth ban)
- 팀장(admin) 전용: 구성원 초대/권한 변경/차단·복구/비밀번호 초기화, 네임태그·툴팁 편집, 상단 고정 알림, 연차 기준 설정, 공지 필독 고정
- 본인만 가능: [내 공간]에서 프로필 사진·한줄 상태·주 담당 사이트/역할·내선번호 수정, 비밀번호 변경

### RLS 요약

- `members`: 활성 + `can_view` 팀원만 읽기(초대 대기자는 본인 행만). **v4**: 비관리자는 안전 컬럼(`name, duty, grade, email, role, can_view, can_write, can_edit, status, last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id`)만 SELECT 가능하고 민감 컬럼(`adjust`, `adjust_note`, `note`, `mail_to`)은 차단. 팀장은 `admin_members()` RPC로 전체 컬럼 조회. 본인 프로필 4필드(`avatar_url`, `status_msg`, `main_sites`, `phone_ext`)·`last_seen_at`만 UPDATE 가능(컬럼 권한 + 트리거로 권한 상승 차단). 역할·권한·상태 변경은 Edge Function(service_role)만.
- `tasks` / `stages`: 읽기는 활성 팀원. 생성은 `can_write`, 수정은 `can_edit` 또는 (본인 담당 + `can_write`), 삭제는 `can_edit`.
- `leaves` (**v4 개인정보 보호**): SELECT는 `is_admin() OR member = my_name()` — 팀장은 전체, 일반 팀원은 **본인 행만**. INSERT/UPDATE/DELETE도 팀장 또는 본인(`can_write`)만. 일정 확인용으로는 `leave_slots()` RPC(SECURITY DEFINER)가 **이름·날짜·구분만** 반환합니다(사유·인수인계·시간·id 없음). 본인 총 연차(기준+개인 증감)는 `my_leave_total()` RPC로 본인 몫만.
- `notices` / `rules`: 읽기 활성 팀원, 쓰기 `can_edit`. 공지 필독 고정은 팀장만(트리거).
- `settings`(연차 기준 등) · `meta` · `name_tags` · `top_alerts`: 읽기 활성 팀원, 쓰기 팀장만.
- `task_logs`: 읽기 활성 팀원, 쓰기는 트리거(SECURITY DEFINER)만 — 클라이언트가 로그를 위조할 수 없습니다.
- `task_comments`: 읽기 활성 팀원, 작성 `can_write`, 수정·삭제는 본인 또는 팀장.
- Storage `avatars` 버킷(public, 2MB, png/jpeg/webp/gif): 업로드·수정은 본인 폴더(`auth.uid()/…`)만, 삭제는 본인 또는 팀장.
- `anon` 역할은 모든 테이블 권한을 회수(비로그인 API 접근 불가).

## 기능 (v2)

- **업무 보드**: 카드형(단계별 1.5px 파스텔 테두리 + 단계 배지), **ClickUp 스타일 리스트형**(단계 아코디언 · 업무명/담당자/네임태그+툴팁/시안 시작일/완료 예정일/상태 · 각 단계 하단 `＋ 업무 추가`), 캘린더·휴가
- **상황판 탭(v4)**: `상황판 | 업무 보드 | 내 공간 | 휴가 | 공지·문서 | 메일 규칙 | 팀구성원 | 설정`. 상황판 = 오늘 챙길 일 요약 스트립(지연·오늘 마감·이슈·타 파트 자료 대기·마감 임박·보류 + 전체 진척률 %) + 업무 요약 KPI 4종 + 단계별 업무 분포 + **업무 브리핑 비서**(보드 데이터만으로 로컬 요약, 외부 AI 호출 0 — 팀장은 팀 전체/팀원은 본인 업무만, 빠른 질문 칩·바로 보기 버튼·문구 복사).
- **PC / 모바일 보기 토글(v4)**: 상단 헤더의 `PC | 모바일` 스위치(localStorage 저장). 데스크톱은 PC 레이아웃 기본, 768px 이하는 모바일 UI 기본이며, 휴대폰에서 `PC`를 누르면 1280px 데스크톱 레이아웃을 화면 폭에 맞춰 축소해 보여줍니다.
- **주요 알림 한 줄 박스(v4)**: 바깥 박스 없이 각각 얇은 한 줄 박스(최대 3개, 말줄임, 개별 ✕ 닫기 · 오늘 하루 보지 않기).
- **카드형 열린 공간(v4)**: 단계 컬럼 배경·테두리·그림자를 제거해 흰 업무 카드만 또렷하게. 보라색 버튼·활성 pill의 그림자/글로우 제거.
- **휴가 한 줄 차감 막대(v4)**: 16일 4등분 칸 막대 → 12px 높이 한 줄 막대(남은 연차만큼 #7C5CFA 채움, 사용 시 감소, 초과 시 코랄). `잔여 X일 / 총 Y일 · 사용 Z일`. 팀원은 본인 연차만 표시.
- **상태 빠른 필터 · 정렬(v3)**: `전체 · 이슈 있음 · 마감 임박 · 순조로움 · 보류` 5종 칩과 `챙길 일 많은 순` 정렬.
- **편집 가능한 진행 단계(v3)**: 팀장이 `[팀원 · 권한 관리] → 진행 단계 편집`에서 단계 추가·이름/부제/색상 수정·순서 변경·삭제. `workflow_stages` 테이블(쓰기 팀장 전용 RLS).
- **하위업무(체크리스트) · 업무 성격별 기본 템플릿(v3)**: `task_subtasks`, `task_type_templates`(이벤트·강좌 → `PC 시안/모바일 화면 작업/배너 작업`, 단독 배너·단순 수정 → 단독). 카드·리스트에서 하위업무 있는 업무는 `0/3` 체크 pill과 미리보기, 없는 업무는 `단독` pill로 구분.
- **누구에게 맡길까요? · 요청 부서 · 수정 회차(v3)**: 업무 등록/상세에서 아바타·역할·진행 중 업무 수를 보여 주는 담당자 카드 선택, 요청 부서(고교부·영어부·운영팀·교재팀 등), 수정 N회차 표시.
- **보류(일정 멈춤) · 딜레이 사유(v3)**: 업무별 `보류` 토글과 `딜레이 이슈 / 타 파트 자료 대기` 구분 + 사유 기록.
- **타임라인 말머리 필터(v3)**: 코멘트·활동 로그를 `전체 · 시안 · 피드백 · 수정 · 승인 · 일정 · 파일 · 회의` 칩으로 달고 필터링.
- **날짜 2종 + 자동 단계 체크**: 날짜 입력은 **시안 시작일(`draft_start_date`)** 과 **완료 예정일(`due`)** 두 개만. 단계를 체크/이동하면 이전 단계가 자동 완료되고 완료 날짜(`stages.end_date`)가 기록됩니다.
- **활동 로그 · 코멘트**: 업무 생성·단계 이동·업무명·담당자·날짜·사이트·갈래·태그 변경을 DB 트리거가 배우·시각과 함께 `task_logs`에 자동 기록. 업무 상세 모달에서 코멘트 스레드.
- **내 공간**: 내 네임카드(프로필 사진 업로드, 한줄 상태, 주 담당 사이트/역할, 이메일·내선번호, 진행 중 업무 수) + 비밀번호 변경, 내 담당 업무, 내 휴가 현황/신청, 팀원 네임카드(보기 전용)
- **상단 주요 알림 배너**: 팀장 고정 알림(긴급/알림) + 필독 공지 + 오늘 휴가자 + 오늘 마감/지연 업무. `오늘 하루 보지 않기` 로 숨길 수 있습니다.
- **팀구성원(팀장 전용, 구 `팀원 · 권한 관리`)**: 구성원 카드(역할·토글·상태·최근 로그인), `＋ 팀원 초대`, `비번 초기화`, `접속 차단/복구`, 네임태그·툴팁 편집, 상단 고정 알림 편집. 역할·직책 배지는 상단 헤더가 아니라 이 탭에서만 표시.
- 기존 기능 유지: 휴가(차감형 20칸 막대·인수인계자·메일 양식), 공지·문서, 메일 규칙, 연차 기준 설정

## 보안 · 비밀 정보

- 프런트엔드(`index.html`)에는 `SUPABASE_URL` 과 **Publishable(anon) 키**만 있습니다. `service_role` 키·DB 비밀번호·임시 비밀번호는 저장소에 없습니다.
- `admin-members` Edge Function은 호출자 JWT를 Supabase Auth로 확인한 뒤 `members`에서 `status='active' AND role='admin' AND can_view` 인지 서버에서 검사합니다. 서비스 키는 Edge Function 런타임 환경변수(`SUPABASE_SERVICE_ROLE_KEY`)만 사용합니다.
- 임시 비밀번호는 팀장이 초대/초기화할 때 Edge Function이 생성해 **그 응답에서 한 번만** 표시합니다.
- 이전 팀 공용 계정(`team@ebsap.co.kr`)은 로그인 차단(ban) 처리했고 어떤 `members` 행과도 연결되어 있지 않아 데이터 접근이 불가합니다.

## 데이터 (2026-12-20 v2 개편)

| 테이블 | 건수 |
| --- | --- |
| members | 7 (테스트팀원 포함) |
| tasks | 40 |
| stages | 200 (업무당 5단계) |
| leaves | 118 |
| notices | 6 |
| rules | 7 |
| settings | 5 |
| meta | 2 |
| name_tags | 3 (기본 예시: 긴급·외부요청·검수중) |
| top_alerts | 2 |

**포함하지 않는 것**: 팀장 전용 평가앱(`ebs-team-eval`)의 평가·정량점수·근태·비중 데이터와 관련 컬럼(`eval/work_type/weight/std_days` 등).

## 스키마 메모

- 문자열 날짜는 `YYYY-MM-DD` 텍스트입니다.
- `tasks.due` = 완료 예정일, `tasks.draft_start_date` = 시안 시작일, `tasks.tags` = `name_tags.id` 배열.
- `stages`는 단계별 `start_date`/`end_date`/`issue`/`note` (v1 데이터 그대로 보존, 자동 완료 시 채워짐).
- `settings.v`는 jsonb (`annual_base`, `hours_per_day`, `rule_first_only`, `rule_exclude_reply`, `rule_exclude_words`).
- v3 추가: `workflow_stages`(편집 가능한 단계 정의, **쓰기 팀장 전용**), `task_subtasks`(읽기 활성 팀원, 추가·토글 `can_write`, 삭제 `can_edit`/담당자/팀장), `task_type_templates`(쓰기 팀장 전용), `tasks.request_dept/revision_round/task_type/hold/delay_kind/delay_reason`, `task_comments.category`.
- `users`는 v1 기기 접속 기록(레거시, 팀장만 SELECT 가능).
- v1(팀 공용 비밀번호)에서 올리는 경우 `supabase/schema.sql`의 [B] 확장 부분과 동일한 `migration_v2.sql`을 SQL Editor에서 실행합니다.
- v2 → v3 업그레이드는 `supabase/migration_v3.sql`을 SQL Editor에서 1회 실행합니다.
- v3 → v4 업그레이드는 `supabase/migration_v4.sql`을 SQL Editor에서 1회 실행합니다(휴가 RLS·RPC·members 컬럼 권한).
- 테스트용 일반 팀원 계정: `테스트팀원` / `test.member@ebsap.co.kr` (role member, can_view·can_write, can_edit=false — 화면 확인용).
