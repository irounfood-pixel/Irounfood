begin;
alter table public.edu_settings drop constraint edu_settings_auth_mode_check;
alter table public.edu_settings alter column auth_mode set default 'email';
update public.edu_settings set auth_mode='email';
alter table public.edu_settings add constraint edu_settings_auth_mode_check check(auth_mode='email');
alter table public.edu_teachers alter column phone drop not null;
alter table public.edu_teachers add column email text not null unique check(email=lower(btrim(email)) and length(email)<=254 and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$');
commit;