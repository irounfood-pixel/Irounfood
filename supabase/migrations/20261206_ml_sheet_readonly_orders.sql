CREATE OR REPLACE FUNCTION public.ml_sheet_readonly_orders(p_sheet_id text, p_token_hash text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_rows jsonb;
begin
 if p_sheet_id is distinct from '1lgXZtokJqUfvBibMmXgEPfu7KjTCteIigU_NcVYndfM' or not exists (
 select 1 from private.partner_sheet_tokens t join public.partner_sheet_sources s using(sheet_id)
 where t.sheet_id=p_sheet_id and t.enabled and s.enabled and s.partner_name='ML' and t.token_hash=p_token_hash
 ) then raise exception 'ML sheet is not authorized'; end if;
 select coalesce(jsonb_agg(x.entry order by x.ship_date desc,x.order_no desc,x.item_id),'[]'::jsonb)
 into v_rows from (
 select o.ship_date,o.order_no,i.id item_id,jsonb_build_object(
 'order_no',o.order_no,'order_date',coalesce(o.order_date,(o.created_at at time zone 'Asia/Seoul')::date)::text,
 'ship_date',o.ship_date::text,'product',coalesce(nullif(i.product_name_snapshot,''),i.kit_name),
 'quantity',i.quantity,'order_status',o.order_status,'tracking',coalesce(d.tracking_numbers,''),
 'ice_small',coalesce(d.ice_small,0),'ice_medium',coalesce(d.ice_medium,0),'ice_large',coalesce(d.ice_large,0),
 'paper_medium',coalesce(d.paper_medium,0),'paper_large',coalesce(d.paper_large,0),
 'photos',(select count(*) from public.order_photos ph where ph.order_id=o.id),
 'source',case when exists(select 1 from public.partner_order_rows r where r.approved_order_id=o.id and r.sheet_id=p_sheet_id and r.status='승인') then '거래처 시트 연결' else '관리자 직접등록' end,
 'item_id',i.id::text
 ) entry
 from public.orders o join public.order_items i on i.order_id=o.id
 left join public.order_shipping_details d on d.order_id=o.id
 where o.deleted_at is null and o.order_status is distinct from '취소'
 and (o.partner_type='ML' or (o.partner_type is null and exists(select 1 from public.partner_order_rows r where r.approved_order_id=o.id and r.sheet_id=p_sheet_id and r.status='승인')))
 order by o.ship_date desc,o.order_no desc,i.id limit 2001
 ) x;
 if jsonb_array_length(v_rows)>2000 then raise exception 'ML sheet export exceeds limit'; end if;
 return v_rows;
end $function$

revoke all on function public.ml_sheet_readonly_orders(text,text) from public, anon, authenticated;
grant execute on function public.ml_sheet_readonly_orders(text,text) to service_role;
