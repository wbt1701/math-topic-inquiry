-- =====================================================================
-- 공통수학 주제탐구 — 수행평가 답안 DB (한 번 실행)
--
-- 다른 앱과 한 프로젝트를 같이 써도 섞이지 않도록 이름을 나눴다.
--   * 데이터: inquiry_private 스키마 (API에 노출되지 않음)
--   * 브라우저가 부르는 함수: public.inq_* 만
--   * 학생: 학교+학번+이름 → 임시 토큰. 저장·사진은 토큰과 접속 시간을 서버에서 검사
--   * 교사: 비밀번호 → 12시간 토큰. salt+sha256 해시만 저장, 같은 IP 10분 8회 실패 시 잠금
-- 비밀번호 설정: 로컬에서 salt 와 sha256(salt || 비밀번호) 를 만든 뒤
--   select inquiry_private.set_teacher_secret('<salt>', '<sha256 hex>');
-- 되돌리기(답안까지 모두 지워짐, 백업 먼저): supabase/rollback.sql
-- =====================================================================

create extension if not exists pgcrypto with schema extensions;

create schema if not exists inquiry_private;
revoke all on schema inquiry_private from public;
revoke all on schema inquiry_private from anon, authenticated;

-- ---------------------------------------------------------------- 테이블
create table inquiry_private.settings (
  id           int primary key default 1 check (id = 1),
  open_at      timestamptz,
  close_at     timestamptz,
  teacher_salt text,
  teacher_hash text,
  updated_at   timestamptz not null default now(),
  check (open_at is null or close_at is null or close_at > open_at)
);
insert into inquiry_private.settings (id) values (1);

create table inquiry_private.students (
  id              uuid primary key default gen_random_uuid(),
  school          text not null default '',
  student_id      text not null check (student_id ~ '^[0-9]{5}$'),
  name            text not null check (char_length(name) between 1 and 20),
  token_hash      text unique,
  token_issued_at timestamptz,
  content         jsonb not null default '{}'::jsonb,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz,
  save_count      int not null default 0,
  unique (school, student_id)
);

create table inquiry_private.images (
  id         uuid primary key default gen_random_uuid(),
  student    uuid not null references inquiry_private.students(id) on delete cascade,
  data       text not null,
  created_at timestamptz not null default now()
);
create index on inquiry_private.images (student, created_at);

create table inquiry_private.teacher_sessions (
  token_hash text primary key,
  expires_at timestamptz not null
);

create table inquiry_private.login_attempts (
  ip text not null,
  at timestamptz not null default now()
);
create index on inquiry_private.login_attempts (ip, at);

alter table inquiry_private.settings enable row level security;
alter table inquiry_private.students enable row level security;
alter table inquiry_private.images enable row level security;
alter table inquiry_private.teacher_sessions enable row level security;
alter table inquiry_private.login_attempts enable row level security;

-- ---------------------------------------------------------------- 내부 도우미
create or replace function inquiry_private.sha(t text) returns text
language sql immutable set search_path = '' as
$$ select encode(extensions.digest(t, 'sha256'), 'hex') $$;

create or replace function inquiry_private.norm_school(p text) returns text
language sql immutable set search_path = '' as $$ select regexp_replace(coalesce(p, ''), '\s+', '', 'g') $$;

create or replace function inquiry_private.new_token() returns text
language sql volatile set search_path = '' as
$$ select encode(extensions.gen_random_bytes(32), 'hex') $$;

create or replace function inquiry_private.is_open() returns boolean
language sql stable set search_path = '' as $$
  select coalesce(open_at <= now() and now() < close_at, false) from inquiry_private.settings where id = 1
$$;

create or replace function inquiry_private.client_ip() returns text
language sql stable set search_path = '' as $$
  -- cf-connecting-ip 는 앞단이 직접 채워 요청자가 속일 수 없다. x-forwarded-for 첫 값은 속일 수 있어 예비로만 쓴다
  select coalesce(
    nullif(trim(h ->> 'cf-connecting-ip'), ''),
    nullif(trim(split_part(h ->> 'x-forwarded-for', ',', 1)), ''),
    'unknown')
  from (select coalesce(nullif(current_setting('request.headers', true), ''), '{}')::json as h) t
$$;

create or replace function inquiry_private.student_by_token(p_token text) returns inquiry_private.students
language plpgsql stable security definer set search_path = '' as $$
declare s inquiry_private.students;
begin
  if p_token is null or length(p_token) < 32 then raise exception 'SESSION_EXPIRED'; end if;
  select * into s from inquiry_private.students where token_hash = inquiry_private.sha(p_token);
  if not found then raise exception 'SESSION_EXPIRED'; end if;
  return s;
end $$;

create or replace function inquiry_private.check_teacher(p_token text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from inquiry_private.teacher_sessions where expires_at < now();
  if p_token is null or not exists (
    select 1 from inquiry_private.teacher_sessions where token_hash = inquiry_private.sha(p_token) and expires_at > now()
  ) then
    raise exception 'TEACHER_AUTH';
  end if;
end $$;

create or replace function inquiry_private.images_json(p_student uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'data', data) order by created_at), '[]'::jsonb)
  from inquiry_private.images where student = p_student
$$;

create or replace function inquiry_private.set_teacher_secret(p_salt text, p_hash text) returns void
language sql security definer set search_path = '' as $$
  update inquiry_private.settings set teacher_salt = p_salt, teacher_hash = lower(p_hash), updated_at = now() where id = 1;
  delete from inquiry_private.teacher_sessions;
$$;

-- ---------------------------------------------------------------- 공개 RPC: 상태
create or replace function public.inq_app_status() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('open_at', open_at, 'close_at', close_at, 'now', now(), 'is_open', inquiry_private.is_open())
  from inquiry_private.settings where id = 1
$$;

-- ---------------------------------------------------------------- 학생 RPC
create or replace function public.inq_student_enter(p_school text, p_student_id text, p_name text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_school text := inquiry_private.norm_school(p_school);
  v_sid  text := trim(coalesce(p_student_id, ''));
  v_name text := regexp_replace(trim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_tok  text := inquiry_private.new_token();
  s inquiry_private.students;
begin
  if char_length(v_school) < 2 or char_length(v_school) > 30 then raise exception 'BAD_SCHOOL'; end if;
  if v_sid !~ '^[0-9]{5}$' then raise exception 'BAD_STUDENT_ID'; end if;
  if char_length(v_name) < 1 or char_length(v_name) > 20 then raise exception 'BAD_NAME'; end if;
  if not inquiry_private.is_open() then raise exception 'CLOSED'; end if;

  select * into s from inquiry_private.students where school = v_school and student_id = v_sid for update;
  if found then
    if s.name <> v_name then raise exception 'NAME_MISMATCH'; end if;
    update inquiry_private.students set token_hash = inquiry_private.sha(v_tok), token_issued_at = now()
      where id = s.id returning * into s;
  else
    insert into inquiry_private.students (school, student_id, name, token_hash, token_issued_at)
      values (v_school, v_sid, v_name, inquiry_private.sha(v_tok), now()) returning * into s;
  end if;

  return jsonb_build_object(
    'token', v_tok, 'school', s.school, 'student_id', s.student_id, 'name', s.name,
    'content', s.content, 'updated_at', s.updated_at, 'images', inquiry_private.images_json(s.id));
end $$;

create or replace function public.inq_student_load(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare s inquiry_private.students := inquiry_private.student_by_token(p_token);
begin
  return jsonb_build_object(
    'school', s.school, 'student_id', s.student_id, 'name', s.name, 'content', s.content,
    'updated_at', s.updated_at, 'images', inquiry_private.images_json(s.id), 'is_open', inquiry_private.is_open());
end $$;

create or replace function public.inq_student_save(p_token text, p_content jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s inquiry_private.students := inquiry_private.student_by_token(p_token); v_at timestamptz;
begin
  if not inquiry_private.is_open() then raise exception 'CLOSED'; end if;
  if p_content is null or jsonb_typeof(p_content) <> 'object' then raise exception 'BAD_CONTENT'; end if;
  if octet_length(p_content::text) > 400000 then raise exception 'TOO_LARGE'; end if;
  update inquiry_private.students set content = p_content, updated_at = now(), save_count = save_count + 1
    where id = s.id returning updated_at into v_at;
  return jsonb_build_object('updated_at', v_at);
end $$;

create or replace function public.inq_student_add_image(p_token text, p_data text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s inquiry_private.students := inquiry_private.student_by_token(p_token); v_id uuid; v_at timestamptz;
begin
  if not inquiry_private.is_open() then raise exception 'CLOSED'; end if;
  if p_data is null or length(p_data) > 1500000
     or p_data !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$' then
    raise exception 'BAD_IMAGE';
  end if;
  if (select count(*) from inquiry_private.images where student = s.id) >= 4 then raise exception 'TOO_MANY_IMAGES'; end if;
  insert into inquiry_private.images (student, data) values (s.id, p_data) returning id into v_id;
  update inquiry_private.students set updated_at = now(), save_count = save_count + 1 where id = s.id returning updated_at into v_at;
  return jsonb_build_object('id', v_id, 'updated_at', v_at);
end $$;

create or replace function public.inq_student_delete_image(p_token text, p_image uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare s inquiry_private.students := inquiry_private.student_by_token(p_token); v_at timestamptz;
begin
  if not inquiry_private.is_open() then raise exception 'CLOSED'; end if;
  delete from inquiry_private.images where id = p_image and student = s.id;
  update inquiry_private.students set updated_at = now(), save_count = save_count + 1 where id = s.id returning updated_at into v_at;
  return jsonb_build_object('updated_at', v_at);
end $$;

-- ---------------------------------------------------------------- 교사 RPC
create or replace function public.inq_teacher_login(p_password text) returns text
language plpgsql security definer set search_path = '' as $$
declare st inquiry_private.settings; v_ip text := inquiry_private.client_ip(); v_tok text;
begin
  delete from inquiry_private.login_attempts where at < now() - interval '1 day';
  if (select count(*) from inquiry_private.login_attempts where ip = v_ip and at > now() - interval '10 minutes') >= 8 then
    raise exception 'TOO_MANY_ATTEMPTS';
  end if;
  select * into st from inquiry_private.settings where id = 1;
  if st.teacher_hash is null or p_password is null
     or inquiry_private.sha(st.teacher_salt || p_password) <> st.teacher_hash then
    insert into inquiry_private.login_attempts (ip) values (v_ip);
    return null; -- 예외를 던지면 위의 실패 기록도 취소되어 잠금이 안 되므로 null 로 알린다
  end if;
  delete from inquiry_private.login_attempts where ip = v_ip;
  v_tok := inquiry_private.new_token();
  insert into inquiry_private.teacher_sessions (token_hash, expires_at) values (inquiry_private.sha(v_tok), now() + interval '12 hours');
  return v_tok;
end $$;

create or replace function public.inq_teacher_logout(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from inquiry_private.teacher_sessions where token_hash = inquiry_private.sha(p_token)
$$;

create or replace function public.inq_teacher_set_window(p_token text, p_open timestamptz, p_close timestamptz) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform inquiry_private.check_teacher(p_token);
  if p_open is null or p_close is null or p_close <= p_open then raise exception 'BAD_WINDOW'; end if;
  update inquiry_private.settings set open_at = p_open, close_at = p_close, updated_at = now() where id = 1;
  return public.inq_app_status();
end $$;

create or replace function public.inq_teacher_list(p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform inquiry_private.check_teacher(p_token);
  return jsonb_build_object(
    'status', public.inq_app_status(),
    'students', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id, 'school', s.school, 'student_id', s.student_id, 'name', s.name, 'content', s.content,
        'created_at', s.created_at, 'updated_at', s.updated_at, 'save_count', s.save_count,
        'image_count', (select count(*) from inquiry_private.images i where i.student = s.id))
        order by s.school, s.student_id)
      from inquiry_private.students s), '[]'::jsonb));
end $$;

create or replace function public.inq_teacher_get_images(p_token text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  perform inquiry_private.check_teacher(p_token);
  return inquiry_private.images_json(p_id);
end $$;

create or replace function public.inq_teacher_delete_student(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform inquiry_private.check_teacher(p_token);
  delete from inquiry_private.students where id = p_id;
end $$;

-- ---------------------------------------------------------------- 권한
revoke all on all functions in schema inquiry_private from public, anon, authenticated;
revoke all on all tables in schema inquiry_private from public, anon, authenticated;

revoke execute on function
  public.inq_app_status(), public.inq_student_enter(text, text, text), public.inq_student_load(text),
  public.inq_student_save(text, jsonb), public.inq_student_add_image(text, text), public.inq_student_delete_image(text, uuid),
  public.inq_teacher_login(text), public.inq_teacher_logout(text), public.inq_teacher_set_window(text, timestamptz, timestamptz),
  public.inq_teacher_list(text), public.inq_teacher_get_images(text, uuid), public.inq_teacher_delete_student(text, uuid)
from public;

grant execute on function
  public.inq_app_status(), public.inq_student_enter(text, text, text), public.inq_student_load(text),
  public.inq_student_save(text, jsonb), public.inq_student_add_image(text, text), public.inq_student_delete_image(text, uuid),
  public.inq_teacher_login(text), public.inq_teacher_logout(text), public.inq_teacher_set_window(text, timestamptz, timestamptz),
  public.inq_teacher_list(text), public.inq_teacher_get_images(text, uuid), public.inq_teacher_delete_student(text, uuid)
to anon, authenticated;
