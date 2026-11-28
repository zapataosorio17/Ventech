-- Ejecutar en Supabase > SQL Editor antes de publicar el panel actualizado.
create or replace function public.delete_category(p_category_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid()
      and active
      and role in ('administrador', 'supervisor', 'empleado')
  ) then
    raise exception using errcode = '42501',
      message = 'Tu cuenta no tiene permisos para eliminar categorías.';
  end if;

  -- Evita que se asigne un producto a la categoría durante la comprobación.
  lock table public.products in share mode;
  if exists (select 1 from public.products where category_id = p_category_id) then
    raise exception using errcode = '23503',
      message = 'Reasigna los productos a otra categoría antes de eliminar esta.';
  end if;

  delete from public.categories where id = p_category_id;
  if not found then
    raise exception 'La categoría ya no existe.';
  end if;
end;
$$;

revoke all on function public.delete_category(bigint) from public, anon;
grant execute on function public.delete_category(bigint) to authenticated;
