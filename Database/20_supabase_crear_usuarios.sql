-- Ejecutar una vez en Supabase > SQL Editor.
-- Completa la creación de cuentas iniciada por un administrador desde el panel.
create or replace function public.admin_configure_new_user(
  p_user_id uuid,
  p_role text,
  p_permissions jsonb default '[]'::jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := lower(trim(coalesce(p_role, 'cliente')));
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid() and active and role = 'administrador'
  ) then
    raise exception using errcode = '42501',
      message = 'Solo un administrador puede crear usuarios.';
  end if;

  if v_role not in ('cliente', 'empleado', 'supervisor', 'administrador') then
    raise exception 'El rol indicado no es válido.';
  end if;

  update public.profiles
  set role = v_role,
      active = true,
      permissions = case
        when v_role = 'cliente' then '[]'::jsonb
        else coalesce(p_permissions, '[]'::jsonb)
      end
  where id = p_user_id;

  if not found then
    raise exception 'No se encontró el perfil de la cuenta nueva.';
  end if;

  -- Las cuentas creadas por un administrador quedan listas para iniciar sesión.
  update auth.users
  set email_confirmed_at = coalesce(email_confirmed_at, now()),
      updated_at = now()
  where id = p_user_id;
end;
$$;

revoke all on function public.admin_configure_new_user(uuid, text, jsonb)
  from public, anon;
grant execute on function public.admin_configure_new_user(uuid, text, jsonb)
  to authenticated;
notify pgrst, 'reload schema';

select
  to_regprocedure('public.admin_configure_new_user(uuid,text,jsonb)') is not null
    as funcion_instalada;
