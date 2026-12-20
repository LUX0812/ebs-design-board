# EBS 공교육디자인팀 공유 보드 — 웹 버전 (v10)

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
| `supabase/schema.sql` | 전체 스키마(v10 포함: 테이블·함수·트리거·RLS·Storage 정책). 새 프로젝트에 1회 실행 |
| `supabase/migration_v3.sql` | v2 → v3 증분 마이그레이션(진행단계·하위업무·템플릿·요청부서/수정회차·보류/딜레이·타임라인 말머리) |
| `supabase/migration_v4.sql` | v3 → v4 증분 마이그레이션(휴가 개인정보 RLS·leave_slots RPC·members 컬럼 최소 권한) |
| `supabase/migration_v5.sql` | v4 → v5 증분 마이그레이션(업무배정 권한 `can_assign`·배정 가드 트리거·`admin_set_permissions` RPC·5단계 개편·`ui_config`·테스트팀원 샘플 데이터) |
| `supabase/migration_v6.sql` | v5 → v6 증분 마이그레이션(팀장 전용 평가 한줄평 `member_eval_notes` 테이블 + 팀장 전용 RLS) |
| `supabase/migration_v7.sql` | v6 → v7 증분 마이그레이션(팀장 전용 `📌 화면 메모` 핀 `leader_ui_pins` 테이블 + 팀장 전용 RLS) |
| `supabase/migration_v8.sql` | v7 → v8 증분 마이그레이션(레거시 `can_edit` 정리 + `guard_task_owner_scope` 트리거) |
| `supabase/migration_v9.sql` | v8 → v9 증분 마이그레이션(권한 모델 단순화: 본인 담당 업무만 수정 · 업무 삭제/타인 업무 편집/공지·문서/메일 규칙/주요 알림은 팀장 전용 RLS·트리거) |
| `supabase/migration_v10.sql` | v9 → v10 증분 마이그레이션(`leader_ui_pins` 일괄 검토 수명주기: `status`·`version_note` + 동기화 트리거) |
| `supabase/functions/admin-members/index.ts` | 팀장(활성 admin) JWT를 검증하는 Edge Function: invite / set_status / reset_password / update_permissions / update_member |

## 로그인 · 권한 구조

- **로그인**: Supabase Auth 이메일 + 비밀번호 (`members.email`). 공개 회원가입(Allow new users to sign up)은 **꺼져** 있습니다.
- **역할(role)**: `admin`(팀장) / `member`(팀원) / `viewer`(열람)
- **권한 토글(v10 — 3개로 단순화)**: `can_view`(보기) · `can_write`(업무등록: 업무 등록·코멘트·본인 휴가·**본인 담당 업무 수정(항상 허용)**) · `can_assign`(업무배정: 담당자 지정 — 팀장은 항상 가능). 각 토글 옆 `?` 도움말 툴팁으로 권한 범위를 설명합니다. 권한이 없는 메뉴·탭·버튼·폼 섹션은 UI에서 숨기고 DB 트리거/RLS로도 막습니다. 권한 저장은 `admin_set_permissions()` RPC(팀장 전용).
- **역할 경계(v9~v10)**: 일반 팀원은 **본인 담당 업무만** 수정(진행 변경)할 수 있고 다른 팀원의 업무는 읽기 전용입니다. **업무 삭제 · 다른 팀원 업무 편집/삭제 · 공지·문서 · 메일 규칙 · 주요 알림 · 화면 메모**는 팀장(활성 admin = 완재 계정) 전용이며 UI와 Supabase RLS·트리거에서 이중 차단합니다. 구 `편집·삭제`(`can_edit`) 토글은 제거했고 컬럼은 레거시로 일반 팀원 항상 false입니다.
- **계정 상태(status)**: `active`(활성) / `invited`(초대 대기 — 첫 로그인 시 자동 활성) / `disabled`(차단 — Auth ban)
- 팀장(admin) 전용: 구성원 초대/권한 변경/차단·복구/비밀번호 초기화, **설정**(진행 단계·메뉴/탭 표시·기능 설정·메일 규칙·기본 연차), 네임태그·툴팁 편집, 상단 고정 알림, 공지·문서 등록/수정/삭제/필독 고정, **팀원 화면 미리보기**, **📌 화면 메모**
- 본인만 가능: [내 공간]에서 프로필 사진·한줄 상태·주 담당 사이트/역할·내선번호 수정, 비밀번호 변경

### RLS 요약

- `members`: 활성 + `can_view` 팀원만 읽기(초대 대기자는 본인 행만). **v4**: 비관리자는 안전 컬럼(`name, duty, grade, email, role, can_view, can_write, can_edit, status, last_seen_at, avatar_url, status_msg, main_sites, phone_ext, ord, auth_user_id`)만 SELECT 가능하고 민감 컬럼(`adjust`, `adjust_note`, `note`, `mail_to`)은 차단. 팀장은 `admin_members()` RPC로 전체 컬럼 조회. 본인 프로필 4필드(`avatar_url`, `status_msg`, `main_sites`, `phone_ext`)·`last_seen_at`만 UPDATE 가능(컬럼 권한 + 트리거로 권한 상승 차단). 역할·권한·상태 변경은 Edge Function(service_role)만.
- `tasks` / `stages`: 읽기는 활성 팀원. 생성은 `can_write`, 수정은 **팀장 또는 본인 담당 + `can_write`**, 삭제는 **팀장만**(v9). `guard_task_owner_scope` 트리거가 본인 담당 업무 외 수정·삭제를 이중 차단합니다. **v5**: `trg_tasks_assign_guard` 트리거가 팀장·`can_assign` 권한자 외의 담당자 배정/변경을 차단합니다(권한 없는 팀원은 본인 이름으로만 등록).
- `task_subtasks`: 읽기 활성 팀원, 추가·수정·삭제는 담당자(또는 팀장)만(v9 `can_modify_task`).
- `leaves` (**v4 개인정보 보호**): SELECT는 `is_admin() OR member = my_name()` — 팀장은 전체, 일반 팀원은 **본인 행만**. INSERT/UPDATE/DELETE도 팀장 또는 본인(`can_write`)만. 일정 확인용으로는 `leave_slots()` RPC(SECURITY DEFINER)가 **이름·날짜·구분만** 반환합니다(사유·인수인계·시간·id 없음). 본인 총 연차(기준+개인 증감)는 `my_leave_total()` RPC로 본인 몫만.
- `notices` / `rules`: 읽기 활성 팀원, **쓰기(등록·수정·삭제)는 팀장(admin)만**(v9). 공지 필독 고정도 팀장만(트리거 + `is_admin()` 정책).
- `leader_ui_pins` (**v7·v10**): 팀장(활성 admin)만 SELECT/INSERT/UPDATE/DELETE 가능. 일반 팀원·열람 계정은 조회 0행, 쓰기 403 — UI에서도 팀장 외 완전 숨김(미리보기 포함).
- `settings`(연차 기준 등) · `meta` · `name_tags` · `top_alerts`: 읽기 활성 팀원, 쓰기 팀장만.
- `task_logs`: 읽기 활성 팀원, 쓰기는 트리거(SECURITY DEFINER)만 — 클라이언트가 로그를 위조할 수 없습니다.
- `task_comments`: 읽기 활성 팀원, 작성 `can_write`, 수정·삭제는 본인 또는 팀장.
- Storage `avatars` 버킷(public, 2MB, png/jpeg/webp/gif): 업로드·수정은 본인 폴더(`auth.uid()/…`)만, 삭제는 본인 또는 팀장.
- `anon` 역할은 모든 테이블 권한을 회수(비로그인 API 접근 불가).

## 기능 (v5 전면 개편)

- **권한별 UI 숨김**: 권한 없는 메뉴·탭·버튼·폼 섹션은 아예 렌더링하지 않습니다. 일반 팀원이 업무를 등록할 때 `누구에게 맡길까요?`(담당자 선택) 영역은 완전히 숨고 본인 이름으로 등록됩니다.
- **세부 권한(팀구성원, v10)**: 팀장이 구성원별로 `보기 · 업무등록 · 업무배정` 3개를 토글합니다(`?` 툴팁 포함). 초대 모달도 동일 3개이며, 역할을 팀장으로 바꾸면 업무배정이 자동 체크됩니다.
- **GNB 슬림 + 내 공간 이동**: 상단 메뉴 pill을 얇게 다듬고, `내 공간`은 GNB에서 빼서 **상단 이름 클릭**으로 엽니다. `메일 규칙`은 GNB에서 빼고 팀장 전용 `[설정]` 안으로 옮겼습니다.
- **상황판 역할 분리**: 팀장은 팀 전체 현황 + **팀원별 현황**(진행 중·지연·이번 주 마감·완료·잔여 연차), 팀원은 **본인 업무만** 개인 대시보드로 봅니다.
- **상황판 정리**: KPI 카드·원형 차트를 없애고 `오늘 챙길 일`(0건 칩 숨김) + **슬림 한 줄 요약**(전체·진행 중·완료·완료율·지연)으로 단순화했습니다.
- **주요 알림**: `상황판`에만 표시. `긴급` → **`중요`** 로 이름을 바꾸고, 두꺼운 둥근 카드 대신 **얇은 구분선으로 나뉜 한 줄 목록**으로 바꿨습니다.
- **업무 보드 범위 토글**: `전체 업무 | 내게 지정된 업무만` 스위치.
- **진행 단계 5단계**: `할 일 > 시안 > 컨펌수정 > 후속작업 > 완료` (기존 검토·수정 업무는 컨펌수정으로 병합, 단계 이력 보존). 단계 편집은 팀장 전용 `[설정]`.
- **리스트형 한 줄 정렬 + 단계 접기/펴기**: 체크 · 업무명 · 구분(단독/하위) · 담당자 · 사이트 · 시작~마감 · 단계가 한 줄에 정렬(40px 행), 단계 그룹은 클릭으로 접고 펼칩니다. 필터 바도 슬림하게 줄였습니다.
- **카드형 이동**: 카드를 다른 단계 열로 **드래그 앤 드롭**하거나 카드의 **단계 선택**으로 바로 옮깁니다.
- **휴가 화면 개편**: 휴가 신청 폼을 맨 위에 두고, 신청자는 로그인한 본인으로 고정, 사유 placeholder `개인사유 (선택)`(비우면 `개인사유`로 저장), 인수인계자는 이름만, 연차 `+/-` 조절 버튼 삭제, 팀장은 전체·팀원은 본인 연차만, `최근 휴가 기록`은 본인 기록만. 메일은 `기본 휴가신청 메일 양식 복사` 버튼 하나만 제공합니다.
- **공지·문서**: 검색 + 갈래(공지·가이드·규정·주요정보·문서) 필터 + 갈래별 묶음 + 접기/펴기 아코디언 카드.
- **팀장 전용 [설정]**: 진행 단계 편집 · 메뉴/탭 표시 · 기능 설정(브리핑 비서·주요 알림·단계별 분포·휴가 메일 양식) · 메일 규칙 · 기본 연차/1일 시간.
- **팀원 화면 미리보기(팀장 전용)**: 상단 헤더의 `👀 팀원 화면 미리보기`를 한 번 누르면 **테스트팀원** 화면으로 즉시 전환(다른 팀원 선택 가능), 같은 조건의 숨김·권한·개인 대시보드·휴가 화면이 그대로 적용되며 보기 전용입니다. 상단 배너의 `팀장 화면으로 돌아가기`로 한 번에 복귀합니다.
- **GNB 알림 배지**: `상황판`(활성 알림 또는 지연·마감·이슈 업무), `업무 보드`(오늘 마감·지연 업무), `공지·문서`(필독 고정)에 빨간 원형 숫자 배지를 표시하고, 해결·닫기 시 즉시 갱신됩니다.
- **레이아웃·타이포 정리**: 좌우 정렬·컨테이너 패딩·세로 간격 토큰 통일, 페이지 제목 > 섹션 > 카드/행 제목 > 본문 > 보조 텍스트 계층 정리.
- **📌 화면 메모(팀장 전용, v7·v10)**: 플로팅 `📌 화면 메모` 버튼(열린 메모 수 배지)을 켜고 화면을 클릭하면 그 자리에 핀 번호와 **말풍선(스피치 버블)** 메모 카드가 붙습니다. 말풍선은 화면 밖으로 나가지 않게 자동으로 좌/우·위/아래 뒤집힘·클램프되며, 클릭하면 편집·완료·삭제 창이 열립니다. `📋 목록` 드로어에 **`진행 중 (N)`**(탭별 묶음 · `📋 수정 요청 전체 복사` · `✅ 일괄 완료 처리` — 버전/메모 입력)과 **`완료 이력 (로그)`**(완료 시각·버전/메모 배치별 기록 · 되돌리기·삭제) 탭이 있습니다. 화면 말풍선은 `status='open'` 핀만 표시하며 Supabase `leader_ui_pins`(팀장 전용 RLS)에 저장되어 PC·아이폰에서 이어집니다.
- **연도별 보기(v7)**: `상황판`·`업무 보드`·`휴가` 상단에 `2025년 · 2026년 · 2027년 · 전체` 연도 pill이 있습니다(기본: 현재 연도, 데이터에 있는 다른 연도는 자동 추가). 업무는 완료 예정일 → 시안 시작일 → 단계 날짜 → 생성일 순으로 연도를 판정하고, 휴가는 `date` 연도로 거릅니다. 상황판 통계·성적표·팀원별 현황·브리핑, 업무 보드, 휴가 현황·기록이 함께 바뀝니다.
- **업무 상세 활동 기록(v7)**: 업무 상세 모달 **맨 아래**에 작은 회색 글씨(11.5px)의 `활동 기록`이 있습니다. 생성·담당자 변경·단계 이동·날짜 변경 등이 시각·작성자와 함께 자동 표시되고, 최근 5줄만 보이다가 5줄을 넘으면 `전체 기록 보기 (+N건)` / `접기` 토글으로 펼칩니다.
- **휴가 규정 · 구분 카드(v7, #12692)**: `휴가` 탭 맨 아래에 ClickUp `[기본 공지 사항] Project Notes`의 「휴가」·「휴가구분」·「휴가 진행 절차」·「연장근무 및 대체휴가 사용규정」을 정리한 정책 카드 6개(휴가 구분·사용 단위 / 사용 일수·공지 원칙 / 병가·배우자 출산휴가·기타 휴무 / 경조휴가 표 / 휴가 진행 절차 4단계 / 연장근무·대체휴가 규정 + `규정 전문 보기` 토글)가 표시됩니다.
- **팀장 전용 성적표 & 한줄평(상황판 맨 아래)**: 팀원별 배정·진행 중·완료·지연 건수와 완료율을 보드 업무에서 자동 집계하고, 팀원별 `평가 한줄평`을 저장합니다(`member_eval_notes`, 팀장 전용 RLS · 팀원 화면·미리보기에서는 숨김). 상세 점수·역량 비중·리포트는 별도 `[팀장전용] 공교육디자인팀 업무평가` 미니앱에서 관리합니다.

## 기능 (v2~v4 유지)

- **업무 보드**: 카드형(단계별 1.5px 파스텔 테두리 + 단계 배지), **ClickUp 스타일 리스트형**(단계 아코디언 · 업무명/담당자/네임태그+툴팁/시안 시작일/완료 예정일/상태 · 각 단계 하단 `＋ 업무 추가`), 캘린더·휴가
- **상황판 탭**: v5 GNB = `상황판 | 업무 보드 | 휴가 | 공지·문서` (+ 팀장 `팀구성원 | 설정`). `내 공간`은 상단 이름 클릭. 상황판에는 오늘 챙길 일 요약, 슬림 한 줄 요약, (팀장) 팀원별 현황, 단계별 업무 분포, **업무 브리핑 비서**(보드 데이터만으로 로컬 요약, 외부 AI 호출 0)가 있습니다.
- **PC / 모바일 보기 토글(v4)**: 상단 헤더의 `PC | 모바일` 스위치(localStorage 저장). 데스크톱은 PC 레이아웃 기본, 768px 이하는 모바일 UI 기본이며, 휴대폰에서 `PC`를 누르면 1280px 데스크톱 레이아웃을 화면 폭에 맞춰 축소해 보여줍니다.
- **주요 알림(v5)**: 상황판 전용, 최대 3개, 얇은 구분선으로 나뉜 한 줄 목록, 개별 ✕ 닫기 · 오늘 하루 보지 않기.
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
| tasks | 48 (테스트팀원 샘플 4건 포함) |
| stages | 222 |
| leaves | 120 (테스트팀원 샘플 포함) |
| notices | 6 |
| rules | 7 |
| settings | 6 (ui_config 포함) |
| member_eval_notes | 팀원별 평가 한줄평 (팀장 전용 RLS) |
| meta | 2 |
| name_tags | 3 (기본 예시: 긴급·외부요청·검수중) |
| top_alerts | 2 |
| leader_ui_pins | 팀장 전용 📌 화면 메모 핀 (status: open/resolved · version_note · resolved_at, 팀장 전용 RLS) |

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
- v4 → v5 업그레이드는 `supabase/migration_v5.sql`을 SQL Editor에서 1회 실행합니다(업무배정 권한·배정 가드·admin_set_permissions RPC·5단계 개편·ui_config·테스트팀원 샘플 데이터).
- v5 → v6 업그레이드는 `supabase/migration_v6.sql`을 SQL Editor에서 1회 실행합니다(팀장 전용 평가 한줄평 테이블 `member_eval_notes` + 팀장 전용 RLS).
- v6 → v7: `supabase/migration_v7.sql` (팀장 전용 화면 메모 `leader_ui_pins` + 팀장 전용 RLS).
- v7 → v8: `supabase/migration_v8.sql` (레거시 `can_edit` 정리 + `guard_task_owner_scope` 트리거).
- v8 → v9: `supabase/migration_v9.sql` (본인 담당 업무만 수정 · 업무 삭제/타인 업무 편집/공지·문서/메일 규칙/주요 알림은 팀장 전용).
- v9 → v10: `supabase/migration_v10.sql` (`leader_ui_pins.status` · `version_note` + `resolved` 동기화 트리거).
- `leader_ui_pins` 컬럼: `id`, `tab`, `tab_label`, `viewmode`(pc/mobile), `board_mode`, `x_pct`/`y_pct`(문서 기준 상대 좌표), `section`/`spot`(가까운 섹션·요소), `text`, `status`(open/resolved), `resolved`, `version_note`, `created_by`, `created_at`, `updated_at`, `resolved_at`.
- 활동 로그(`task_logs`)는 DB 트리거 `log_task_change`가 자동 기록(생성·단계 이동·담당자 변경·날짜 변경·업무명·태그 등)하며 클라이언트 쓰기는 불가합니다.
- v5 `settings.v` 추가 키: `ui_config` = `{ tabs: {dashboard, board, leave, notice}, features: {briefing, alerts, stage_dist, leave_mail} }`.
- v5 단계: 0 할 일 / 1 시안 / 2 컨펌수정 / 3 후속작업 / 4 완료 (기존 검토·수정 업무는 2 컨펌수정으로 병합).
- 테스트용 일반 팀원 계정: `테스트팀원` / `test.member@ebsap.co.kr` (role member, can_view·can_write, can_edit=false — 화면 확인용). v5 샘플 업무 4건(`[테스트] …` — 할일·시안·컨펌수정·완료)과 샘플 휴가 2건이 연결되어 있어 팀장의 `팀원 화면 미리보기`나 이 계정 로그인으로 팀원 화면을 바로 확인할 수 있습니다.
