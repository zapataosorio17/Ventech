-- Ventech - consulta y seguimiento de pedidos desde el panel administrativo.
-- Ejecutar una vez en Supabase > SQL Editor.

create or replace function public.admin_list_orders()
returns table (
  id bigint,
  created_at timestamptz,
  status text,
  total numeric,
  department text,
  city text,
  address text,
  neighborhood text,
  payment_method text,
  customer_email text,
  items jsonb
)
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if not exists (
    select 1 from public.profiles
    where profiles.id = auth.uid()
      and profiles.active
      and profiles.role in ('administrador', 'supervisor', 'empleado')
  ) then
    raise exception using errcode = '42501', message = 'No tienes permisos para consultar las ventas.';
  end if;

  return query
  select
    orders.id,
    orders.created_at,
    orders.status,
    orders.total,
    orders.department,
    orders.city,
    orders.address,
    orders.neighborhood,
    orders.payment_method,
    users.email::text,
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'id', order_items.product_id,
          'name', order_items.product_name,
          'qty', order_items.quantity,
          'unitPrice', order_items.unit_price,
          'discount', order_items.discount_percent,
          'vat', order_items.vat_percent,
          'lineTotal', order_items.line_total,
          'color', order_items.selected_color
        ) order by order_items.id
      ) filter (where order_items.id is not null),
      '[]'::jsonb
    ) as items
  from public.orders
  left join auth.users on users.id = orders.customer_id
  left join public.order_items on order_items.order_id = orders.id
  group by orders.id, users.email
  order by orders.created_at desc;
end;
$$;

create or replace function public.admin_update_order_status(
  p_order_id bigint,
  p_status text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_status text := lower(trim(coalesce(p_status, '')));
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid()
      and active
      and role in ('administrador', 'supervisor', 'empleado')
  ) then
    raise exception using errcode = '42501', message = 'No tienes permisos para actualizar pedidos.';
  end if;

  if v_status not in ('procesando', 'en_camino', 'entregado') then
    raise exception 'Estado de pedido no válido.';
  end if;

  update public.orders
  set status = v_status, updated_at = now()
  where id = p_order_id and status <> 'cancelado';

  if not found then
    raise exception 'No se encontró el pedido o ya está cancelado.';
  end if;

  return v_status;
end;
$$;

revoke all on function public.admin_list_orders() from public, anon;
revoke all on function public.admin_update_order_status(bigint, text) from public, anon;
grant execute on function public.admin_list_orders() to authenticated;
grant execute on function public.admin_update_order_status(bigint, text) to authenticated;

notify pgrst, 'reload schema';
