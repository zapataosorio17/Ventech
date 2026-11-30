-- MIGRACION CONSOLIDADA DE USUARIOS VENTECH
-- Ejecutar completa una sola vez en Supabase > SQL Editor.

create extension if not exists pgcrypto with schema extensions;

-- Crea automáticamente el perfil de cada cuenta nueva.
create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name, role, active, permissions)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'full_name', new.email, 'Usuario'),
    'cliente',
    true,
    '[]'::jsonb
  )
  on conflict (id) do update
    set email = excluded.email,
        full_name = coalesce(nullif(public.profiles.full_name, ''), excluded.full_name);
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert or update of email, raw_user_meta_data on auth.users
  for each row execute function public.handle_new_auth_user();

-- Recupera cuentas existentes que no alcanzaron a crear su perfil.
insert into public.profiles (id, email, full_name, role, active, permissions)
select
  u.id,
  u.email,
  coalesce(u.raw_user_meta_data ->> 'full_name', u.email, 'Usuario'),
  'cliente',
  true,
  '[]'::jsonb
from auth.users u
where not exists (select 1 from public.profiles p where p.id = u.id)
on conflict (id) do nothing;

create or replace function public.admin_set_profile_active(p_user_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and active and role = 'administrador') then
    raise exception using errcode = '42501', message = 'Solo un administrador puede modificar usuarios.';
  end if;
  if p_user_id = auth.uid() and not p_active then
    raise exception 'No puedes inhabilitar tu propia cuenta.';
  end if;
  update public.profiles set active = p_active where id = p_user_id;
  if not found then raise exception 'El usuario no existe.'; end if;
end; $$;

create or replace function public.admin_delete_user(p_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and active and role = 'administrador') then
    raise exception using errcode = '42501', message = 'Solo un administrador puede eliminar usuarios.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'No puedes eliminar tu propia cuenta administradora.';
  end if;
  delete from auth.users where id = p_user_id;
  if not found then raise exception 'El usuario no existe.'; end if;
end; $$;

create or replace function public.admin_change_user_password(p_user_id uuid, p_new_password text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and active and role = 'administrador') then
    raise exception using errcode = '42501', message = 'Solo un administrador puede cambiar contraseñas.';
  end if;
  if length(coalesce(p_new_password, '')) < 8 then
    raise exception 'La contraseña debe tener mínimo 8 caracteres.';
  end if;
  update auth.users
  set encrypted_password = extensions.crypt(p_new_password, extensions.gen_salt('bf')),
      updated_at = now()
  where id = p_user_id;
  if not found then raise exception 'El usuario no existe.'; end if;
end; $$;

revoke all on function public.admin_set_profile_active(uuid, boolean) from public, anon;
revoke all on function public.admin_delete_user(uuid) from public, anon;
revoke all on function public.admin_change_user_password(uuid, text) from public, anon;
grant execute on function public.admin_set_profile_active(uuid, boolean) to authenticated;
grant execute on function public.admin_delete_user(uuid) to authenticated;
grant execute on function public.admin_change_user_password(uuid, text) to authenticated;

notify pgrst, 'reload schema';

select
  to_regprocedure('public.admin_set_profile_active(uuid,boolean)') is not null as estado,
  to_regprocedure('public.admin_delete_user(uuid)') is not null as eliminar,
  to_regprocedure('public.admin_change_user_password(uuid,text)') is not null as contrasena,
  (select count(*) from auth.users) as cuentas_auth,
  (select count(*) from public.profiles) as perfiles;
