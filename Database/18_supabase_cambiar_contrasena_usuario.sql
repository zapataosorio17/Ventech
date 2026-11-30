-- Ejecutar una vez en Supabase > SQL Editor.
-- Permite exclusivamente a administradores cambiar contraseñas desde el panel.
create extension if not exists pgcrypto with schema extensions;

create or replace function public.admin_change_user_password(
  p_user_id uuid,
  p_new_password text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1
    from public.profiles
    where id = auth.uid()
      and active
      and role = 'administrador'
  ) then
    raise exception using errcode = '42501',
      message = 'Solo un administrador puede cambiar contraseñas.';
  end if;

  if length(coalesce(p_new_password, '')) < 8 then
    raise exception 'La contraseña debe tener mínimo 8 caracteres.';
  end if;

  update auth.users
  set encrypted_password = extensions.crypt(
        p_new_password,
        extensions.gen_salt('bf')
      ),
      updated_at = now()
  where id = p_user_id;

  if not found then
    raise exception 'El usuario no existe.';
  end if;
end;
$$;

revoke all on function public.admin_change_user_password(uuid, text)
  from public, anon;
grant execute on function public.admin_change_user_password(uuid, text)
  to authenticated;

notify pgrst, 'reload schema';

select
  to_regprocedure('public.admin_change_user_password(uuid,text)') is not null
    as funcion_instalada,
  has_function_privilege(
    'authenticated',
    'public.admin_change_user_password(uuid,text)',
    'EXECUTE'
  ) as permiso_correcto;
