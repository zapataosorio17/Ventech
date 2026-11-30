-- Ejecutar una vez en Supabase > SQL Editor.
-- Habilita/inactiva perfiles y elimina cuentas desde el panel administrativo.
create or replace function public.admin_set_profile_active(p_user_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid() and active and role = 'administrador'
  ) then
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
  if not exists (
    select 1 from public.profiles
    where id = auth.uid() and active and role = 'administrador'
  ) then
    raise exception using errcode = '42501', message = 'Solo un administrador puede eliminar usuarios.';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'No puedes eliminar tu propia cuenta administradora.';
  end if;
  delete from auth.users where id = p_user_id;
  if not found then raise exception 'El usuario no existe.'; end if;
end; $$;

revoke all on function public.admin_set_profile_active(uuid, boolean) from public, anon;
revoke all on function public.admin_delete_user(uuid) from public, anon;
grant execute on function public.admin_set_profile_active(uuid, boolean) to authenticated;
grant execute on function public.admin_delete_user(uuid) to authenticated;
notify pgrst, 'reload schema';

select
  to_regprocedure('public.admin_set_profile_active(uuid,boolean)') is not null as estado_instalado,
  to_regprocedure('public.admin_delete_user(uuid)') is not null as eliminar_instalado;
