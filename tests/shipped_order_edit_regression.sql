begin;
do $test$
declare oid uuid; a public.products%rowtype; b public.products%rowtype; ia bigint; ib bigint;
 ts timestamptz; fields jsonb; qa numeric; qb numeric; tx_count bigint; snap jsonb;
begin
 perform set_config('request.jwt.claim.sub',(select user_id::text from public.admin_users limit 1),true);
 select * into a from products where active=true and deduction_qty>0 and inventory_item_id is not null order by id limit 1;
 select * into b from products where active=true and deduction_qty>0 and inventory_item_id is not null and inventory_item_id<>a.inventory_item_id order by id limit 1;
 if a.id is null or b.id is null then raise exception 'missing fixtures';end if;
 update inventory_items set current_qty=10000,active=true where id in(a.inventory_item_id,b.inventory_item_id);
 insert into orders(customer_name,address,ship_date,receive_method) values('출고수정 테스트','실제배송금지',current_date,'방문수령') returning id into oid;
 insert into order_items(order_id,product_id,kit_name,product_name_snapshot,quantity,unit_price_snapshot,inventory_item_id_snapshot,inventory_deduction_snapshot)
 values(oid,a.id,a.name,a.name,2,1234,a.inventory_item_id,a.deduction_qty) returning id into ia;
 fields:=jsonb_build_object('customer_name','출고수정 테스트','address','실제배송금지','ship_date',current_date,'receive_method','방문수령');
 perform public.ship_order_v2(oid);
 select updated_at into ts from orders where id=oid;
 perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',a.id,'quantity',4)));
 if (select current_qty from inventory_items where id=a.inventory_item_id)<>10000-4*a.deduction_qty then raise exception 'increase failed';end if;
 if (select unit_price_snapshot from order_items where id=ia)<>1234 then raise exception 'price changed';end if;
 select updated_at into ts from orders where id=oid;
 perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',a.id,'quantity',1)));
 if (select current_qty from inventory_items where id=a.inventory_item_id)<>10000-a.deduction_qty then raise exception 'decrease failed';end if;
 select updated_at into ts from orders where id=oid;
 perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3),jsonb_build_object('product_id',a.id,'quantity',2)));
 if (select current_qty from inventory_items where id=a.inventory_item_id)<>10000-2*a.deduction_qty or (select current_qty from inventory_items where id=b.inventory_item_id)<>10000-3*b.deduction_qty then raise exception 'replace/add failed';end if;
 select updated_at into ts from orders where id=oid;
 perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3)));
 if (select current_qty from inventory_items where id=a.inventory_item_id)<>10000 then raise exception 'delete restore failed';end if;
 select count(*) into tx_count from inventory_transactions where reference_id=oid::text;
 select updated_at into ts from orders where id=oid;
 perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3)));
 if tx_count<>(select count(*) from inventory_transactions where reference_id=oid::text) then raise exception 'repeat deducted again';end if;
 update inventory_items set current_qty=0 where id=b.inventory_item_id;
 select jsonb_agg(to_jsonb(x) order by id) into snap from order_items x where order_id=oid;
 select updated_at into ts from orders where id=oid;
 begin
  perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',4)));
  raise exception 'insufficient stock accepted';
 exception when raise_exception then if sqlerrm not like '재고가 부족%' then raise;end if;end;
 if snap is distinct from(select jsonb_agg(to_jsonb(x) order by id) from order_items x where order_id=oid) or tx_count<>(select count(*) from inventory_transactions where reference_id=oid::text) then raise exception 'rollback failed';end if;
 if (select order_status from orders where id=oid)<>'출고완료' then raise exception 'status changed';end if;
 begin
  perform public.admin_update_order_v2(oid,ts-interval '1 day',fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3)));
  raise exception 'stale allowed';
 exception when raise_exception then if sqlerrm not like '다른 작업에서%' then raise;end if;end;
 update orders set order_status='취소' where id=oid;
 select updated_at into ts from orders where id=oid;
 begin
  perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3)));
  raise exception 'canceled allowed';
 exception when raise_exception then if sqlerrm not like '주문접수·준비중·출고완료%' then raise;end if;end;
 perform set_config('request.jwt.claim.sub','',true);
 begin
  perform public.admin_update_order_v2(oid,ts,fields,jsonb_build_array(jsonb_build_object('item_id',ia,'product_id',b.id,'quantity',3)));
  raise exception 'anonymous allowed';
 exception when raise_exception then if sqlerrm not like '관리자 권한%' then raise;end if;end;
end $test$;
select 'PASS: increase/decrease/replacement/add/delete/no double deduction/stock rollback/status/stale/canceled/auth' as result;
rollback;