-- 되돌리기: 주제탐구 앱의 함수와 답안을 모두 지운다. 실행 전에 반드시 답안을 백업할 것.
drop function if exists public.inq_app_status();
drop function if exists public.inq_student_enter(text, text, text);
drop function if exists public.inq_student_load(text);
drop function if exists public.inq_student_save(text, jsonb);
drop function if exists public.inq_student_add_image(text, text);
drop function if exists public.inq_student_delete_image(text, uuid);
drop function if exists public.inq_teacher_login(text);
drop function if exists public.inq_teacher_logout(text);
drop function if exists public.inq_teacher_set_window(text, timestamptz, timestamptz);
drop function if exists public.inq_teacher_list(text);
drop function if exists public.inq_teacher_get_images(text, uuid);
drop function if exists public.inq_teacher_delete_student(text, uuid);
drop schema if exists inquiry_private cascade;
