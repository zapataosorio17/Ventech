-- Ejecutar una vez en Supabase > SQL Editor.
-- Permite que el panel administrativo liste perfiles sin exponerlos a clientes.
create or replace function public.admin_list_profiles()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profiles jsonb;
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid()
      and active
      and role in ('administrador', 'supervisor')
  ) then
    raise exception using errcode = '42501',
      message = 'Tu cuenta no tiene permisos para consultar usuarios.';
  end if;

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'email', p.email,
        'full_name', p.full_name,
        'role', p.role,
        'active', p.active,
        'permissions', coalesce(to_jsonb(p.permissions), '[]'::jsonb)
      )
      order by lower(coalesce(p.full_name, p.email, ''))
    ),
    '[]'::jsonb
  ) into v_profiles
  from public.profiles p;

  return v_profiles;
end;
$$;

revoke all on function public.admin_list_profiles() from public, anon;
grant execute on function public.admin_list_profiles() to authenticated;
notify pgrst, 'reload schema';

select
  to_regprocedure('public.admin_list_profiles()') is not null as funcion_instalada,
  has_function_privilege('authenticated', 'public.admin_list_profiles()', 'EXECUTE') as permiso_correcto;
