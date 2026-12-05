-- Ventech - reparación de cancelación para pedidos históricos.
-- Resuelve el producto por product_id y, para registros antiguos cuyo
-- product_id quedó NULL, utiliza product_name como respaldo.

create or replace function public.cancel_order(p_order_id bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_order public.orders%rowtype;
  v_item record;
  v_product public.products%rowtype;
  v_variants jsonb;
  v_variant_index integer;
  v_variant_stock integer;
begin
  if v_user_id is null then
    raise exception 'Debes iniciar sesion para cancelar el pedido.';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id and customer_id = v_user_id
  for update;

  if not found then
    raise exception 'El pedido no existe o no pertenece a tu cuenta.';
  end if;

  if lower(v_order.status) = 'cancelado' then
    raise exception 'El pedido ya fue cancelado.';
  end if;

  if lower(v_order.status) <> 'procesando' then
    raise exception 'Solo se pueden cancelar pedidos en estado procesando.';
  end if;

  for v_item in
    select product_id, product_name, quantity, selected_color
    from public.order_items
    where order_id = p_order_id
    order by id
  loop
    select * into v_product
    from public.products
    where (v_item.product_id is not null and id = v_item.product_id)
       or (v_item.product_id is null and lower(name) = lower(v_item.product_name))
    order by case when id = v_item.product_id then 0 else 1 end, id desc
    limit 1
    for update;

    if not found then
      raise exception 'No se encontro el producto % del pedido.',
        coalesce(v_item.product_name, v_item.product_id::text, '(sin identificar)');
    end if;

    v_variants := coalesce(v_product.color_variants, '[]'::jsonb);
    v_variant_index := null;
    v_variant_stock := null;

    if jsonb_array_length(v_variants) > 0 then
      select (position - 1)::integer,
             coalesce((variant->>'stock')::integer, 0)
        into v_variant_index, v_variant_stock
      from jsonb_array_elements(v_variants) with ordinality as entry(variant, position)
      where v_item.selected_color is null
         or lower(coalesce(variant->>'color', '')) = lower(v_item.selected_color)
      order by position
      limit 1;

      if v_variant_index is null then
        raise exception 'No se encontro el color % del producto %.',
          coalesce(v_item.selected_color, '(sin color)'), v_product.name;
      end if;

      v_variants := jsonb_set(
        v_variants,
        array[v_variant_index::text, 'stock'],
        to_jsonb(v_variant_stock + v_item.quantity),
        false
      );

      update public.products
      set color_variants = v_variants
      where id = v_product.id;
    else
      update public.products
      set stock = coalesce(stock, 0) + v_item.quantity
      where id = v_product.id;
    end if;

    -- Repara el vínculo histórico para futuras operaciones.
    update public.order_items
    set product_id = v_product.id
    where order_id = p_order_id
      and product_id is null
      and lower(product_name) = lower(v_item.product_name);
  end loop;

  update public.orders
  set status = 'cancelado', updated_at = now()
  where id = p_order_id;

  return jsonb_build_object(
    'id', p_order_id,
    'status', 'cancelado',
    'message', 'Pedido cancelado. El inventario fue restaurado.'
  );
end;
$$;

revoke all on function public.cancel_order(bigint) from public;
revoke all on function public.cancel_order(bigint) from anon;
grant execute on function public.cancel_order(bigint) to authenticated;

comment on function public.cancel_order(bigint) is
  'Cancela pedidos procesando, restaura inventario y repara product_id nulos por nombre.';

notify pgrst, 'reload schema';

select
  to_regprocedure('public.cancel_order(bigint)')::text as funcion,
  has_function_privilege(
    'authenticated',
    'public.cancel_order(bigint)',
    'EXECUTE'
  ) as execute_authenticated;
