# EBS 공교육디자인팀 공유 보드 — 웹 버전

EBS 공교육디자인팀의 업무·일정·휴가 공유 보드(피클 미니앱 `ebs-team-board`)를 **GitHub Pages + Supabase**로 옮긴 외부 웹버전입니다.
팀원은 접속 주소만 열고 **팀 공용 비밀번호**를 입력하면 바로 사용할 수 있습니다.

- 사이트: https://lux0812.github.io/ebs-design-board/
- Supabase 프로젝트: `ebs-design-board` (org `LUX0812's Org`, Free, 리전 `ap-northeast-2` 서울, project ref `bmhorfasedigfblawbez`)

## 무엇이 들어 있나

| 파일 | 설명 |
| --- | --- |
| `index.html` | 화면 전체(단일 파일). 피클 미니앱 UI 그대로 + Supabase JS SDK 직접 연동 + 팀 공용 비밀번호 잠금 화면 |
| `supabase/schema.sql` | Supabase(Postgres) 테이블 9개 + RLS 정책 (다시 만들 때 사용) |

기능: 업무 보드(카드형 기본 · 리스트형 · 캘린더·휴가, 단계 필터/담당자/사이트/갈래/검색, 단계 완료 체크 시 다음 단계 이동, 업무 등록·수정·삭제), 휴가(연차 현황 막대, 신청, 인수인계자, 메일 양식, 기록 취소), 공지·문서(필독 고정), 메일 규칙(키워드 규칙, 회신 제외, 본문으로 시험), 설정(팀장 전용: 연차 기준·구성원·접속자·등급별 권한).

**포함하지 않는 것**: 팀장 전용 평가앱(`ebs-team-eval`)의 평가·정량점수·근태·비중 데이터와 평가 관련 컬럼. 이 저장소와 Supabase 프로젝트에는 팀 공유 보드 데이터만 있습니다.

## 보안 구조

- 프런트엔드에는 Supabase **Publishable(anon) 키**만 들어 있습니다(`index.html` 상단 `SUPABASE_URL`, `SUPABASE_ANON_KEY`). `service_role`/secret 키는 어디에도 넣지 않습니다.
- 로그인: 팀 공용 계정 1개(`team@ebsap.co.kr`)로 `supabase.auth.signInWithPassword`. 잠금 화면에서 비밀번호를 입력하면 내부적으로 로그인되며, 상단 **로그아웃** 버튼으로 해제할 수 있습니다. 팀 공용 비밀번호는 저장소에 적지 않고 팀 내부 채널로만 공유합니다.
- **RLS(Row Level Security)**: 9개 테이블 모두 RLS 활성화. `authenticated` 역할에만 SELECT/INSERT/UPDATE/DELETE 정책 허용, `anon`은 테이블 권한 자체를 회수(비밀번호 없이 API로 접근 불가). 정책에는 JWT email이 `team@ebsap.co.kr`일 것도 함께 확인합니다.
- Supabase Auth의 **공개 회원가입(Allow new users to sign up) 꺼짐** — anon 키로 임의 가입해 authenticated가 되는 경로를 막았습니다.
- 첫 접속 시 팀원 목록에서 본인 이름을 고르면 그 기기에 기억됩니다(이름·등급에 따라 화면 권한이 정해짐: 1등급 팀장=설정/접속자 관리, 2~3등급=업무·공지·규칙 작성, 4등급=본인 업무·본인 휴가, 5등급=보기 전용). 화면 권한은 예전 미니앱과 같은 규칙입니다.

## 데이터 (2026-12-20 이관 기준)

피클 미니앱 SQLite(`board.sqlite3`, 무손실 유지)에서 그대로 옮겼습니다.

| 테이블 | 건수 |
| --- | --- |
| members | 6 |
| tasks | 40 |
| stages | 200 (업무당 5단계) |
| leaves | 118 |
| notices | 6 |
| rules | 7 |
| settings | 5 |
| meta | 2 |

## 스키마 메모

- 문자열 날짜는 모두 `YYYY-MM-DD` 텍스트입니다(원본과 동일).
- `stages`는 원본의 `start`/`end` 컬럼을 예약어 충돌을 피해 `start_date`/`end_date`로 두었고, 화면에서는 원래 이름대로 씁니다.
- `settings.v`는 jsonb입니다(예: `rule_first_only`, `rule_exclude_reply`, `rule_exclude_words`, `annual_base`, `hours_per_day`).
- `users`는 피클의 X-User 대신 **브라우저(기기) 키 → 고른 이름** 기록입니다(설정 화면의 "접속자" 목록).
