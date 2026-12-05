
begin;
create table public.edu_admins (user_id uuid primary key references auth.users(id) on delete cascade);
create table public.edu_teachers (
 id uuid primary key default gen_random_uuid(), auth_user_id uuid unique references auth.users(id) on delete set null,
 name text not null check(length(btrim(name)) between 1 and 100), phone text not null unique check(phone ~ '^\+82[0-9]{9,10}$'),
 active boolean not null default true, region text, notes text, created_at timestamptz not null default now());
create table public.edu_institutions (
 id uuid primary key default gen_random_uuid(), name text not null check(length(btrim(name)) between 1 and 200),
 kind text, address text, photo_allowed boolean not null default false, publicity_allowed boolean not null default false,
 retention_days integer not null default 365 check(retention_days between 1 and 365), created_at timestamptz not null default now());
create table public.edu_classes (
 id uuid primary key default gen_random_uuid(), institution_id uuid not null references public.edu_institutions(id),
 teacher_id uuid not null references public.edu_teachers(id), class_date date not null, starts_at time, ends_at time,
 topic text not null check(length(btrim(topic)) between 1 and 200), planned_count integer check(planned_count>=0),
 status text not null default 'scheduled' check(status in ('scheduled','cancelled')),
 created_at timestamptz not null default now(), check(ends_at is null or starts_at is null or ends_at>starts_at));
create table public.edu_class_reports (
 id uuid primary key default gen_random_uuid(), class_id uuid not null unique references public.edu_classes(id),
 actual_count integer not null check(actual_count between 0 and 10000), feedback text not null default '' check(length(feedback)<=4000),
 consent_checked boolean not null default false, submitted_at timestamptz not null default now());
create table public.edu_class_photos (
 id uuid primary key default gen_random_uuid(), class_id uuid not null references public.edu_classes(id),
 drive_file_id text not null unique, upload_id uuid not null unique, mime_type text not null check(mime_type in ('image/jpeg','image/png','image/webp')),
 size_bytes integer not null check(size_bytes between 1 and 2097152), expires_at timestamptz not null, 
 deletion_status text not null default 'active' check(deletion_status in ('active','pending','failed','deleted')),
 created_at timestamptz not null default now(), deleted_at timestamptz);
create table public.edu_support_tickets (
 id uuid primary key default gen_random_uuid(), teacher_id uuid not null references public.edu_teachers(id),
 category text not null check(category in ('login','schedule','photo','materials','kit','report','other')),
 subject text not null check(length(btrim(subject)) between 1 and 200), body text not null check(length(btrim(body)) between 1 and 4000),
 status text not null default 'open' check(status in ('open','in_progress','answered','closed')),
 created_at timestamptz not null default now());
create table public.edu_support_replies (
 id uuid primary key default gen_random_uuid(), ticket_id uuid not null references public.edu_support_tickets(id),
 author_id uuid not null references auth.users(id), body text not null check(length(btrim(body)) between 1 and 4000),
 created_at timestamptz not null default now());
create table public.edu_faq (
 id uuid primary key default gen_random_uuid(), category text not null, question text not null, answer text not null,
 published boolean not null default false, sort_order integer not null default 0);
create table public.edu_error_logs (
 id uuid primary key default gen_random_uuid(), teacher_id uuid references public.edu_teachers(id),
 code text not null check(code ~ '^[A-Z0-9_]{1,60}$'), page text not null check(page in ('teacher','class-admin','teacher-support','class-gallery')),
 created_at timestamptz not null default now());
create table public.edu_notices (
 id uuid primary key default gen_random_uuid(), title text not null, body text not null,
 published boolean not null default false, created_at timestamptz not null default now());
create table public.edu_audit_logs (
 id uuid primary key default gen_random_uuid(), actor_id uuid references auth.users(id) on delete set null,
 event text not null, entity_id uuid, created_at timestamptz not null default now());
create table public.edu_settings (
 id boolean primary key default true check(id), retention_days integer not null default 365 check(retention_days between 1 and 365),
 max_photos integer not null default 20 check(max_photos between 1 and 20), target_photo_bytes integer not null default 512000,
 auth_mode text not null default 'phone' check(auth_mode='phone'), photo_store text not null default 'existing_drive' check(photo_store='existing_drive'),
 notify_channel text not null default 'email' check(notify_channel='email'), roster_mode text not null default 'manual' check(roster_mode='manual'));
create table public.edu_notification_outbox (
 id uuid primary key default gen_random_uuid(), ticket_id uuid not null unique references public.edu_support_tickets(id),
 status text not null default 'pending' check(status in ('pending','sending','sent','failed')),
 attempts integer not null default 0, next_attempt_at timestamptz not null default now(), created_at timestamptz not null default now());
insert into public.edu_settings(id) values(true);
create index edu_classes_teacher_date_idx on public.edu_classes(teacher_id,class_date);
create index edu_classes_institution_idx on public.edu_classes(institution_id);
create index edu_photos_class_idx on public.edu_class_photos(class_id);
create index edu_photos_expiry_idx on public.edu_class_photos(expires_at) where deletion_status='active';
create index edu_tickets_teacher_idx on public.edu_support_tickets(teacher_id);
create index edu_replies_ticket_idx on public.edu_support_replies(ticket_id);

-- No public or anonymous access. Admin membership is separately provisioned.
do $$ declare n text; begin
 foreach n in array array['edu_admins','edu_teachers','edu_institutions','edu_classes','edu_class_reports','edu_class_photos','edu_support_tickets','edu_support_replies','edu_faq','edu_error_logs','edu_notices','edu_audit_logs','edu_settings','edu_notification_outbox'] loop
 execute format('alter table public.%I enable row level security',n);
 execute format('revoke all on public.%I from public, anon, authenticated',n);
 execute format('grant select, insert, update, delete on public.%I to service_role',n);
 end loop;
end $$;
grant select on public.edu_admins to authenticated;
create policy edu_admin_self on public.edu_admins for select to authenticated using(user_id=(select auth.uid()));

-- Admin operations on business tables; server-only writes for files, errors, audit and mail.
do $$ declare n text; begin
 foreach n in array array['edu_teachers','edu_institutions','edu_classes','edu_class_reports','edu_support_tickets','edu_support_replies','edu_faq','edu_notices','edu_settings'] loop
 execute format('grant select,insert,update,delete on public.%I to authenticated',n);
 execute format('create policy edu_admin_all on public.%I for all to authenticated using (exists(select 1 from public.edu_admins a where a.user_id=(select auth.uid()))) with check (exists(select 1 from public.edu_admins a where a.user_id=(select auth.uid())))',n);
 end loop;
 foreach n in array array['edu_class_photos','edu_error_logs','edu_audit_logs','edu_notification_outbox'] loop
 execute format('grant select on public.%I to authenticated',n);
 execute format('create policy edu_admin_read on public.%I for select to authenticated using (exists(select 1 from public.edu_admins a where a.user_id=(select auth.uid())))',n);
 end loop;
end $$;
create policy edu_teacher_self on public.edu_teachers for select to authenticated using(active and auth_user_id=(select auth.uid()));
create policy edu_teacher_classes on public.edu_classes for select to authenticated using(exists(select 1 from public.edu_teachers t where t.id=teacher_id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_institutions on public.edu_institutions for select to authenticated using(exists(select 1 from public.edu_classes c join public.edu_teachers t on t.id=c.teacher_id where c.institution_id=edu_institutions.id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_reports_read on public.edu_class_reports for select to authenticated using(exists(select 1 from public.edu_classes c join public.edu_teachers t on t.id=c.teacher_id where c.id=class_id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_reports_insert on public.edu_class_reports for insert to authenticated with check(exists(select 1 from public.edu_classes c join public.edu_teachers t on t.id=c.teacher_id where c.id=class_id and c.status='scheduled' and t.active and t.auth_user_id=(select auth.uid())));
-- File identifiers remain server/admin only; teacher access via future checked server endpoint.
create policy edu_teacher_tickets_read on public.edu_support_tickets for select to authenticated using(exists(select 1 from public.edu_teachers t where t.id=teacher_id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_tickets_insert on public.edu_support_tickets for insert to authenticated with check(status='open' and exists(select 1 from public.edu_teachers t where t.id=teacher_id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_replies_read on public.edu_support_replies for select to authenticated using(exists(select 1 from public.edu_support_tickets q join public.edu_teachers t on t.id=q.teacher_id where q.id=ticket_id and t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_faq_read on public.edu_faq for select to authenticated using(published and exists(select 1 from public.edu_teachers t where t.active and t.auth_user_id=(select auth.uid())));
create policy edu_teacher_notice_read on public.edu_notices for select to authenticated using(published and exists(select 1 from public.edu_teachers t where t.active and t.auth_user_id=(select auth.uid())));
-- Queue writes are performed in the same transaction by a private trigger.
create schema if not exists edu_private;
revoke all on schema edu_private from public, anon, authenticated;
create function edu_private.queue_ticket() returns trigger language plpgsql security definer set search_path='' as $$
begin insert into public.edu_notification_outbox(ticket_id) values(new.id); return new; end $$;
revoke all on function edu_private.queue_ticket() from public, anon, authenticated;
create trigger edu_ticket_queue after insert on public.edu_support_tickets for each row execute function edu_private.queue_ticket();
commit;
