DO $patch$
DECLARE d text;
BEGIN
 select pg_get_functiondef('public.admin_update_order_v2(uuid,timestamptz,jsonb,jsonb)'::regprocedure) into d;
 if position('v_shipped_adjustment' in d)>0 then return;end if;
 if position('v_order.order_status not in (''주문접수'',''준비중'')' in d)=0 then raise exception 'Unexpected order edit definition';end if;
 d:=replace(d,'v_keep bigint[]:=array[]::bigint[];','v_keep bigint[]:=array[]::bigint[]; v_shipped_adjustment record;');
 d:=replace(d,'v_order.order_status not in (''주문접수'',''준비중'')','v_order.order_status not in (''주문접수'',''준비중'',''출고완료'')');
 d:=replace(d,'주문접수·준비중 주문만 수정할 수 있습니다. 출고완료·취소 주문은 수정할 수 없습니다.','주문접수·준비중·출고완료 주문만 수정할 수 있습니다. 취소 주문은 수정할 수 없습니다.');
 d:=replace(d,' update public.orders set',
 $adjust$
 if v_order.order_status='출고완료' then
  if exists(select 1 from public.order_items where order_id=p_order_id and
    (inventory_item_id_snapshot is null or inventory_deduction_snapshot is null or inventory_deduction_snapshot<=0)) then
   raise exception '출고완료 주문의 상품별 재고 연결을 확인해주세요.';
  end if;
  if not exists(select 1 from public.inventory_transactions where reference_type='order' and reference_id=p_order_id::text) then
   raise exception '기존 출고 재고 이력을 확인할 수 없습니다. 재고 이력을 먼저 확인해주세요.';
  end if;
  -- Reconcile against posted movements, including earlier corrections; unchanged saves are no-ops.
  for v_shipped_adjustment in
   with wanted as (
    select inventory_item_id_snapshot as inventory_item_id,sum(quantity*inventory_deduction_snapshot) as qty
    from public.order_items where order_id=p_order_id group by inventory_item_id_snapshot
   ), posted as (
    select inventory_item_id,sum(delta) as delta from public.inventory_transactions
    where reference_type='order' and reference_id=p_order_id::text group by inventory_item_id
   )
   select coalesce(w.inventory_item_id,p.inventory_item_id) as inventory_item_id,
    -coalesce(w.qty,0)-coalesce(p.delta,0) as delta
   from wanted w full join posted p using(inventory_item_id)
   where -coalesce(w.qty,0)-coalesce(p.delta,0)<>0
   order by coalesce(w.inventory_item_id,p.inventory_item_id)
  loop
   perform private.record_inventory_movement(v_shipped_adjustment.inventory_item_id,
    v_shipped_adjustment.delta,'재고조정','출고완료 주문 품목·수량 수정',null,null,'order',p_order_id::text);
  end loop;
 end if;
 update public.orders set$adjust$);
 execute d;
END $patch$;