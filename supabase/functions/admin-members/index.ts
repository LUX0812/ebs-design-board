// EBS 공교육디자인팀 공유 보드 — 팀장(관리자) 전용 구성원 관리 Edge Function (v14)
// ---------------------------------------------------------------------------
// 호출자 JWT가 활성 'admin' 구성원인지 서버에서 확인한 뒤,
//  1) invite             : 새 팀원 초대(임시 비밀번호로 Auth 계정 생성 + members 행 연결)
//  2) set_status         : 접속 차단/복구 (members.status + Auth ban/unban)
//  3) reset_password     : 임시 비밀번호 발급
//  4) update_permissions : 역할(팀장/팀원/열람) + 권한 토글(보기/쓰기/편집·삭제/업무배정)
//  5) update_member      : 직책·메모·휴가 수신자·연차 증감·이메일 등 구성원 정보 수정
//  6) delete             : 구성원 삭제 (LUX 전용)
// 를 수행합니다.
//
// v14 LUX 소유자 잠금 (Supabase 대시보드에서만 바꿀 수 있는 lux_config.lux_auth_uid 기준):
//  · 대상이 LUX 계정(auth_user_id)이면 LUX 본인만 모든 작업 가능 (다른 admin 포함 403)
//  · 누구의 이메일도 LUX 계정 이메일로 바꿀 수 없음 (invite·update_member 모두 403)
//  · 팀장 역할 부여/회수(승격·강등)는 LUX 호출자만 가능 (403)
//  · 다른 팀장(admin) 계정의 상태·권한 변경도 LUX 호출자만 가능 (403)
//  · 모든 구성원 관리 작업(초대·비번 초기화·역할/권한 변경·차단/복구·삭제)을
//    admin_audit_logs 에 기록 (읽기는 LUX 계정만)
// SUPABASE_SERVICE_ROLE_KEY는 Edge Function 런타임 환경변수에만 있으며 저장소/프런트엔드에
// 절대 들어가지 않습니다.
// ---------------------------------------------------------------------------
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...CORS, "Content-Type": "application/json; charset=utf-8" },
  });
}

function tempPassword() {
  const upper = "ABCDEFGHJKLMNPQRSTUVWXYZ";
  const lower = "abcdefghijkmnpqrstuvwxyz";
  const digits = "23456789";
  const all = upper + lower + digits;
  const buf = new Uint8Array(10);
  crypto.getRandomValues(buf);
  let out = "";
  for (let i = 0; i < 10; i++) out += all[buf[i] % all.length];
  // 숫자·대문자·소문자 각 1개 이상 보장
  const pick = (set: string, n: number) => set[n % set.length];
  out = pick(upper, buf[0]) + pick(lower, buf[1]) + pick(digits, buf[2]) + out.slice(3);
  return out + "!";
}

const ROLES = ["admin", "member", "viewer"];

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ ok: false, error: "POST 요청만 허용됩니다." }, 405);

  const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const authHeader = req.headers.get("Authorization") || "";
  const token = authHeader.replace(/^Bearer\s+/i, "").trim();
  if (!token) return json({ ok: false, error: "로그인이 필요합니다." }, 401);

  const { data: userData, error: userErr } = await admin.auth.getUser(token);
  if (userErr || !userData?.user) return json({ ok: false, error: "로그인 세션이 올바르지 않습니다." }, 401);

  const { data: caller, error: callerErr } = await admin
    .from("members").select("*").eq("auth_user_id", userData.user.id).maybeSingle();
  if (callerErr) return json({ ok: false, error: "구성원 정보를 확인하지 못했습니다." }, 500);
  if (!caller || caller.status !== "active" || caller.role !== "admin" || !caller.can_view) {
    return json({ ok: false, error: "팀장(관리자)만 사용할 수 있습니다." }, 403);
  }

  // ---- LUX 소유자 고정 ID (lux_config 1행 · 대시보드에서만 변경) ----
  const { data: cfg, error: cfgErr } = await admin
    .from("lux_config").select("lux_auth_uid, lux_email").eq("id", 1).maybeSingle();
  if (cfgErr) return json({ ok: false, error: "LUX 소유자 설정을 확인하지 못했습니다." }, 500);
  const LUX_UID: string = String(cfg?.lux_auth_uid || "");
  if (!LUX_UID) return json({ ok: false, error: "LUX 소유자 설정(lux_config)이 비어 있습니다." }, 500);

  const { data: luxMember } = await admin
    .from("members").select("name,email").eq("auth_user_id", LUX_UID).maybeSingle();
  const LUX_EMAIL = String(luxMember?.email || cfg?.lux_email || "").trim().toLowerCase();
  const callerIsLux = caller.auth_user_id === LUX_UID;
  const isLuxAuth = (uid: any) => !!uid && String(uid) === LUX_UID;
  const isLuxEmail = (em: any) => !!em && String(em).trim().toLowerCase() === LUX_EMAIL;

  async function audit(action: string, target: any, detail: Record<string, any>) {
    try {
      await admin.from("admin_audit_logs").insert({
        actor_name: caller.name || "",
        actor_auth_uid: caller.auth_user_id || null,
        actor_email: caller.email || "",
        action,
        target_name: target?.name || "",
        target_auth_uid: target?.auth_user_id || null,
        detail: detail || {},
      });
    } catch (_) { /* 감사 로그 실패가 본 작업을 막지 않도록 */ }
  }

  const DENY_LUX = "LUX(완재) 계정은 LUX 본인만 관리할 수 있습니다.";
  const DENY_ADMIN_ROLE = "팀장 역할 부여·회수는 LUX(완재) 계정만 할 수 있습니다.";
  const DENY_OTHER_ADMIN = "다른 팀장 계정은 LUX(완재) 계정만 관리할 수 있습니다.";

  let body: Record<string, any> = {};
  try { body = await req.json(); } catch (_) { /* empty */ }
  const action = String(body.action || "");

  try {
    // ------------------------------------------------------------ invite
    if (action === "invite") {
      const name = String(body.name || "").trim();
      const email = String(body.email || "").trim().toLowerCase();
      const role = ROLES.includes(body.role) ? body.role : "member";
      const canView = body.can_view !== false;
      const canWrite = body.can_write !== false;
      const canEdit = body.can_edit === true; // 기본 꺼짐: 타인 업무 편집·삭제는 명시적으로 켤 때만
      const canAssign = !!body.can_assign;
      const duty = String(body.duty || "").trim().slice(0, 40);
      if (!name) return json({ ok: false, error: "이름을 입력하세요." }, 400);
      if (name.length > 20) return json({ ok: false, error: "이름은 20자 이내로 입력하세요." }, 400);
      if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) return json({ ok: false, error: "올바른 이메일을 입력하세요." }, 400);

      // 규칙 2: 누구의 이메일도 LUX 이메일로 바꿀 수 없음
      if (isLuxEmail(email)) return json({ ok: false, error: "LUX(완재) 계정의 이메일은 다른 구성원에게 사용할 수 없습니다." }, 403);
      // 규칙 3: 팀장으로 초대(승격)는 LUX만
      if (role === "admin" && !callerIsLux) return json({ ok: false, error: DENY_ADMIN_ROLE }, 403);

      const { data: dupEmail } = await admin.from("members").select("name").eq("email", email).maybeSingle();
      if (dupEmail && dupEmail.name !== name) return json({ ok: false, error: "이미 다른 구성원이 쓰는 이메일입니다." }, 409);
      const { data: dupName } = await admin.from("members").select("*").eq("name", name).maybeSingle();
      // 규칙 1: 대상이 LUX 계정이면 LUX 본인만
      if (dupName && isLuxAuth(dupName.auth_user_id) && !callerIsLux) return json({ ok: false, error: DENY_LUX }, 403);
      if (dupName && dupName.role === "admin" && !callerIsLux) return json({ ok: false, error: DENY_OTHER_ADMIN }, 403);
      if (dupName && dupName.auth_user_id) return json({ ok: false, error: "이미 로그인 계정이 연결된 이름입니다. 다른 이름을 쓰거나 [비번 초기화]를 이용하세요." }, 409);

      const { data: existingUsers, error: listErr } = await admin.auth.admin.listUsers({ page: 1, perPage: 1000 });
      if (listErr) return json({ ok: false, error: "Auth 사용자 목록을 확인하지 못했습니다." }, 500);
      const sameEmail = (existingUsers?.users || []).find((u: any) => (u.email || "").toLowerCase() === email);
      if (sameEmail && isLuxAuth(sameEmail.id) && !callerIsLux) return json({ ok: false, error: DENY_LUX }, 403);

      const pw = tempPassword();
      let authUser: any = null;
      if (sameEmail) {
        // 이미 Auth에 같은 이메일 계정이 있으면(예: 이전 초대 실패 후 재시도) 비밀번호를 새로 지정해 재사용
        if (sameEmail.id !== userData.user.id) {
          const { data: linked } = await admin.from("members").select("name").eq("auth_user_id", sameEmail.id).maybeSingle();
          if (linked && linked.name !== name) {
            return json({ ok: false, error: "이 이메일은 다른 구성원 계정으로 이미 연결되어 있습니다." }, 409);
          }
          const { data: upd, error: updErr } = await admin.auth.admin.updateUserById(sameEmail.id, {
            password: pw, email_confirm: true, ban_duration: "none", user_metadata: { name, must_change_password: true },
          });
          if (updErr) return json({ ok: false, error: "기존 Auth 계정을 갱신하지 못했습니다: " + updErr.message }, 500);
          authUser = upd.user;
        } else {
          return json({ ok: false, error: "이 이메일은 호출자(팀장) 본인 계정입니다." }, 400);
        }
      } else {
        const { data: created, error: createErr } = await admin.auth.admin.createUser({
          email, password: pw, email_confirm: true, user_metadata: { name, must_change_password: true },
        });
        if (createErr || !created?.user) {
          return json({ ok: false, error: "Auth 계정을 만들지 못했습니다: " + (createErr?.message || "알 수 없는 오류") }, 500);
        }
        authUser = created.user;
      }

      let memberRow: any = null;
      if (dupName) {
        const { data: updRow, error: updRowErr } = await admin.from("members").update({
          auth_user_id: authUser.id, email, role, can_view: canView, can_write: canWrite, can_edit: canEdit, can_assign: canAssign,
          status: "invited", duty: duty || dupName.duty || "", must_change_password: true,
        }).eq("name", name).select().single();
        if (updRowErr) {
          await admin.auth.admin.deleteUser(authUser.id).catch(() => {});
          return json({ ok: false, error: "구성원 행을 연결하지 못했습니다: " + updRowErr.message }, 500);
        }
        memberRow = updRow;
      } else {
        const { data: maxRow } = await admin.from("members").select("ord").order("ord", { ascending: false }).limit(1).maybeSingle();
        const ord = (Number(maxRow?.ord) || 0) + 1;
        const { data: insRow, error: insErr } = await admin.from("members").insert({
          name, duty, email, mail_to: "", note: "", adjust: 0, adjust_note: "",
          grade: role === "admin" ? 1 : (role === "viewer" ? 5 : 4), ord,
          auth_user_id: authUser.id, role, can_view: canView, can_write: canWrite, can_edit: canEdit, can_assign: canAssign, status: "invited", must_change_password: true,
        }).select().single();
        if (insErr) {
          await admin.auth.admin.deleteUser(authUser.id).catch(() => {});
          return json({ ok: false, error: "구성원을 추가하지 못했습니다: " + insErr.message }, 500);
        }
        memberRow = insRow;
      }
      await audit("invite", memberRow, { email, role, can_view: canView, can_write: canWrite, can_assign: canAssign, duty });
      return json({ ok: true, member: memberRow, email, temp_password: pw });
    }

    // 공통: 대상 구성원 조회
    const name = String(body.name || "").trim();
    if (!name) return json({ ok: false, error: "대상 구성원 이름이 필요합니다." }, 400);
    const { data: target, error: targetErr } = await admin.from("members").select("*").eq("name", name).maybeSingle();
    if (targetErr) return json({ ok: false, error: "구성원을 찾지 못했습니다." }, 500);
    if (!target) return json({ ok: false, error: "해당 이름의 구성원이 없습니다." }, 404);

    // 규칙 1: 대상이 LUX 계정이면 LUX 본인만 (다른 admin 포함 403)
    if (isLuxAuth(target.auth_user_id) && !callerIsLux) return json({ ok: false, error: DENY_LUX }, 403);
    // 다른 팀장(admin) 계정의 상태·권한·비번·정보 변경은 LUX만
    if (target.role === "admin" && target.name !== caller.name && !callerIsLux) {
      return json({ ok: false, error: DENY_OTHER_ADMIN }, 403);
    }

    // ------------------------------------------------------------ delete (LUX 전용)
    if (action === "delete") {
      if (!callerIsLux) return json({ ok: false, error: "구성원 삭제는 LUX(완재) 계정만 할 수 있습니다." }, 403);
      if (target.name === caller.name) return json({ ok: false, error: "본인(팀장) 계정은 삭제할 수 없습니다." }, 400);
      if (target.role === "admin") {
        const { count } = await admin.from("members").select("name", { count: "exact", head: true })
          .eq("role", "admin").eq("status", "active");
        if ((count || 0) <= 1) return json({ ok: false, error: "마지막 팀장 계정은 삭제할 수 없습니다." }, 400);
      }
      if (target.auth_user_id) {
        const { error: delAuthErr } = await admin.auth.admin.deleteUser(target.auth_user_id);
        if (delAuthErr) return json({ ok: false, error: "Auth 계정을 삭제하지 못했습니다: " + delAuthErr.message }, 500);
      }
      const { error: delRowErr } = await admin.from("members").delete().eq("name", target.name);
      if (delRowErr) return json({ ok: false, error: "구성원을 삭제하지 못했습니다: " + delRowErr.message }, 500);
      await audit("delete", target, { email: target.email, role: target.role });
      return json({ ok: true, deleted: target.name });
    }

    // ------------------------------------------------------------ set_status
    if (action === "set_status") {
      const status = body.status === "disabled" ? "disabled" : (body.status === "active" ? "active" : null);
      if (!status) return json({ ok: false, error: "status는 disabled 또는 active 입니다." }, 400);
      if (status === "disabled" && target.name === caller.name) {
        return json({ ok: false, error: "본인(팀장) 계정은 차단할 수 없습니다." }, 400);
      }
      if (status === "disabled" && target.role === "admin") {
        const { count } = await admin.from("members").select("name", { count: "exact", head: true })
          .eq("role", "admin").eq("status", "active");
        if ((count || 0) <= 1) return json({ ok: false, error: "마지막 팀장 계정은 차단할 수 없습니다." }, 400);
      }
      if (target.auth_user_id) {
        const { error: banErr } = await admin.auth.admin.updateUserById(target.auth_user_id, {
          ban_duration: status === "disabled" ? "876000h" : "none",
        });
        if (banErr) return json({ ok: false, error: "Auth 계정 상태를 바꾸지 못했습니다: " + banErr.message }, 500);
      }
      const newStatus = status === "active" && !target.last_seen_at && target.status === "invited" ? "invited" : status;
      const { data: row, error: updErr } = await admin.from("members")
        .update({ status: newStatus }).eq("name", target.name).select().single();
      if (updErr) return json({ ok: false, error: "구성원 상태를 바꾸지 못했습니다: " + updErr.message }, 500);
      await audit(status === "disabled" ? "ban" : "unban", target, { from: target.status, to: newStatus });
      return json({ ok: true, member: row });
    }

    // ------------------------------------------------------------ reset_password
    if (action === "reset_password") {
      if (!target.auth_user_id) return json({ ok: false, error: "로그인 계정이 아직 연결되지 않은 구성원입니다. 초대를 먼저 해 주세요." }, 400);
      const pw = tempPassword();
      const { error: pwErr } = await admin.auth.admin.updateUserById(target.auth_user_id, { password: pw, user_metadata: { name: target.name, must_change_password: true } });
      if (pwErr) return json({ ok: false, error: "비밀번호를 초기화하지 못했습니다: " + pwErr.message }, 500);
      await admin.from("members").update({ must_change_password: true }).eq("name", target.name);
      await audit("password_reset", target, { email: target.email });
      return json({ ok: true, email: target.email, temp_password: pw });
    }

    // ------------------------------------------------------------ update_permissions
    if (action === "update_permissions") {
      const role = ROLES.includes(body.role) ? body.role : target.role;
      const canView = body.can_view === undefined ? target.can_view : !!body.can_view;
      const canWrite = body.can_write === undefined ? target.can_write : !!body.can_write;
      const canEdit = body.can_edit === undefined ? target.can_edit : !!body.can_edit;
      const canAssign = body.can_assign === undefined ? !!target.can_assign : !!body.can_assign;
      if (canEdit && !canWrite) return json({ ok: false, error: "'편집·삭제' 권한은 '업무등록' 권한이 있을 때만 켤 수 있습니다." }, 400);
      if (target.name === caller.name && (role !== "admin" || !canView)) {
        return json({ ok: false, error: "본인(팀장) 계정의 팀장 권한·보기 권한은 해제할 수 없습니다." }, 400);
      }
      // 규칙 3: 팀장 승격(admin 으로 변경) / 팀장 강등(admin 에서 변경)은 LUX만
      if (role !== target.role && (role === "admin" || target.role === "admin") && !callerIsLux) {
        return json({ ok: false, error: DENY_ADMIN_ROLE }, 403);
      }
      if (target.role === "admin" && role !== "admin") {
        const { count } = await admin.from("members").select("name", { count: "exact", head: true })
          .eq("role", "admin").eq("status", "active");
        if ((count || 0) <= 1) return json({ ok: false, error: "마지막 팀장 계정은 팀장 권한을 해제할 수 없습니다." }, 400);
      }
      const changed = role !== target.role || canView !== target.can_view || canWrite !== target.can_write
        || canEdit !== target.can_edit || canAssign !== !!target.can_assign;
      if (!changed) return json({ ok: true, member: target });
      const { data: row, error: updErr } = await admin.from("members").update({
        role, can_view: canView, can_write: canWrite, can_edit: canEdit, can_assign: canAssign,
      }).eq("name", target.name).select().single();
      if (updErr) return json({ ok: false, error: "권한을 저장하지 못했습니다: " + updErr.message }, 500);
      await audit(role !== target.role ? "role_change" : "permission_change", target, {
        before: { role: target.role, can_view: target.can_view, can_write: target.can_write, can_edit: target.can_edit, can_assign: target.can_assign },
        after: { role, can_view: canView, can_write: canWrite, can_edit: canEdit, can_assign: canAssign },
      });
      return json({ ok: true, member: row });
    }

    // ------------------------------------------------------------ update_member
    if (action === "update_member") {
      const upd: Record<string, any> = {};
      if (body.duty !== undefined) upd.duty = String(body.duty || "").slice(0, 40);
      if (body.note !== undefined) upd.note = String(body.note || "").slice(0, 120);
      if (body.mail_to !== undefined) upd.mail_to = String(body.mail_to || "").slice(0, 120);
      if (body.adjust !== undefined) {
        const a = Number(body.adjust);
        if (isNaN(a)) return json({ ok: false, error: "증감 일수는 숫자입니다." }, 400);
        upd.adjust = Math.max(-30, Math.min(30, a));
      }
      if (body.adjust_note !== undefined) upd.adjust_note = String(body.adjust_note || "").slice(0, 120);
      let emailFrom = "", emailTo = "";
      if (body.email !== undefined) {
        const em = String(body.email || "").trim().toLowerCase();
        if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(em)) return json({ ok: false, error: "올바른 이메일을 입력하세요." }, 400);
        if (em !== (target.email || "").toLowerCase()) {
          // 규칙 2: 누구의 이메일도 LUX 이메일로 바꿀 수 없음
          if (isLuxEmail(em)) return json({ ok: false, error: "누구의 이메일도 LUX(완재) 계정의 이메일로 바꿀 수 없습니다." }, 403);
          const { data: dupEmail } = await admin.from("members").select("name").eq("email", em).maybeSingle();
          if (dupEmail && dupEmail.name !== target.name) return json({ ok: false, error: "이미 다른 구성원이 쓰는 이메일입니다." }, 409);
          if (target.auth_user_id) {
            const { error: emErr } = await admin.auth.admin.updateUserById(target.auth_user_id, { email: em, email_confirm: true });
            if (emErr) return json({ ok: false, error: "로그인 이메일을 바꾸지 못했습니다: " + emErr.message }, 500);
          }
          upd.email = em;
          emailFrom = target.email || "";
          emailTo = em;
        }
      }
      if (!Object.keys(upd).length) return json({ ok: true, member: target });
      const { data: row, error: updErr } = await admin.from("members").update(upd).eq("name", target.name).select().single();
      if (updErr) return json({ ok: false, error: "구성원 정보를 저장하지 못했습니다: " + updErr.message }, 500);
      await audit("member_update", target, {
        fields: Object.keys(upd),
        ...(emailTo ? { email_from: emailFrom, email_to: emailTo } : {}),
        ...(upd.duty !== undefined ? { duty: upd.duty } : {}),
        ...(upd.adjust !== undefined ? { adjust: upd.adjust } : {}),
      });
      return json({ ok: true, member: row });
    }

    return json({ ok: false, error: "알 수 없는 요청입니다: " + action }, 400);
  } catch (e) {
    return json({ ok: false, error: "처리 중 오류가 발생했습니다: " + String((e as Error)?.message || e) }, 500);
  }
});
