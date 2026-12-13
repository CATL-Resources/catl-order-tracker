-- TITLE: Document chain v2, step 1 - QuickBooks half (estimate, our PO, Moly bill, customer invoice)
-- Plan: CRLE Analysis project doc claude/plan-2026-12-08-document-chain-v2.md.
-- READ-ONLY on QuickBooks: it reads the copies qb-order-compare keeps (qb_docs, qb_doc_lines). Nothing is sent to anyone.
-- Live in production: applied 8 Dec 2026 (pasted by Chandy) and 13 Dec 2026 (rules round: Chest Bar, stock pumps, slots,
-- add-on POs, partial invoices, $1 rounding). Safe to run again: tables if-not-exists, functions replaced, inserts skip existing.
-- Uses "x := (select ...)" instead of "select ... into x": the Supabase SQL Editor misreads the latter as creating table x.
--
-- What it does for every active unit (orders.archived_at is null), every hour at :41 (after qb-order-compare at :23):
--   1. Finds the unit's papers (our PO by contract number, Moly bill linked to it, invoice by serial/CATL/contract,
--      estimate the invoice came from or same customer + same main item). A paper carrying this unit's numbers but made
--      out to someone else is never used; it is listed as a difference instead.
--   2. Fills slots catl_estimate, catl_purchase_order, qb_bill, catl_customer_invoice (only empty ones or its own).
--   3. Compares option by option by QuickBooks product id; sides and quantities count. Estimate vs PO without prices,
--      PO vs bill and estimate vs invoice with prices (gaps under $1 are rounding).
--   4. One hub_alerts row (kind doc_chain) when the set of units with differences changes.
--   5. Heartbeat robot_heartbeats 'doc-chain-qb'; hub_robot_problems() alarms when broken or 90 minutes late.
--
-- Rules from Chandy, 8 Dec 2026: Tarp Rack, Electric Winch and Chest Bar are made or supplied by CATL (not Moly options);
-- Chest Bar is NOT Moly's Brisket Bar; pumps are sometimes ordered on a unit's PO just for stock; Yoke Carrier, Heavy Yoke
-- Carrier, the yoke set-ups (welded onto the chute) and the yoke trailers are all different products; Hydraulic Lower - Wide
-- Body and Hydraulic Lower Squeeze Xtra Power WB are different options.

create table if not exists public.doc_item_aliases (
  item_id text primary key,
  role text not null check (role in ('same_as', 'ignore', 'catl_supplied')),
  same_as_item_id text,
  note text,
  created_by text not null default 'claude',
  created_at timestamptz not null default now(),
  constraint doc_item_aliases_same_as_has_target check ((role = 'same_as') = (same_as_item_id is not null))
);
alter table public.doc_item_aliases enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'doc_item_aliases' and policyname = 'doc_item_aliases_staff') then
    create policy doc_item_aliases_staff on public.doc_item_aliases for all to authenticated
      using ((select public.is_staff())) with check ((select public.is_staff()));
  end if;
end $$;

insert into public.doc_item_aliases (item_id, role, note)
select distinct l.item_id, 'ignore', 'money line: ' || min(l.item_name)
  from public.qb_doc_lines l
 where l.item_id is not null
   and (l.item_name ~* '^Equipment Service:Freight' or l.item_name ~* '^Equipment Discount' or l.item_name ~* 'sales tax'
        or l.item_name ~* 'down ?payment')
 group by l.item_id
on conflict (item_id) do nothing;

insert into public.doc_item_aliases (item_id, role, note)
select x.item_id, 'catl_supplied', x.note
  from (values ('829', 'Tarp Rack: CATL supplies it, not a Moly option (Chandy 8 Dec 2026)'),
               ('830', 'Electric Winch and Mount: CATL supplies it, not a Moly option (Chandy 8 Dec 2026)'),
               ('1039', 'Chest Bar: CATL makes it; not the Moly Brisket Bar (Chandy 8 Dec 2026)')) x(item_id, note)
 where exists (select 1 from public.qb_doc_lines l where l.item_id = x.item_id)
on conflict (item_id) do nothing;

create table if not exists public.doc_stock_items (
  item_id text primary key,
  note text,
  created_at timestamptz not null default now()
);
alter table public.doc_stock_items enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'doc_stock_items' and policyname = 'doc_stock_items_staff') then
    create policy doc_stock_items_staff on public.doc_stock_items for all to authenticated
      using ((select public.is_staff())) with check ((select public.is_staff()));
  end if;
end $$;
insert into public.doc_stock_items (item_id, note)
select distinct l.item_id, 'pump: sometimes ordered for stock on a unit''s PO (Chandy 8 Dec 2026): ' || l.item_name
  from public.qb_doc_lines l
 where l.item_id in ('308', '309', '912', '1080', '111')
on conflict (item_id) do nothing;

create or replace function public.doc_chain_names_agree(a text, b text)
returns boolean language sql immutable set search_path = public as $$
  select coalesce(a, '') <> '' and coalesce(b, '') <> '' and (
    regexp_replace(lower(a), '[^a-z0-9]', '', 'g') = regexp_replace(lower(b), '[^a-z0-9]', '', 'g')
    or exists (
      select 1
        from regexp_split_to_table(lower(a), '[^a-z0-9]+') x,
             regexp_split_to_table(lower(b), '[^a-z0-9]+') y
       where length(x) >= 4 and length(y) >= 4
         and x not in ('ranch', 'ranches', 'cattle', 'angus', 'company', 'farms', 'farm', 'land', 'livestock')
         and y not in ('ranch', 'ranches', 'cattle', 'angus', 'company', 'farms', 'farm', 'land', 'livestock')
         and (x like y || '%' or y like x || '%')))
$$;

create or replace function public.doc_chain_side(p text)
returns text language sql immutable set search_path = public as $$
  select case
    when p ~* '\m(both|dual)\M' then 'both'
    when p ~* '\mleft\M' and p ~* '\mright\M' then 'both'
    when p ~* '\mleft\M' then 'left'
    when p ~* '\mright\M' then 'right'
  end
$$;

create or replace function public.doc_chain_lines(p_type text, p_id text)
returns table (option_key text, label text, qty numeric, side text, amount numeric, detail text, catl_supplied boolean)
language sql stable set search_path = public as $$
  select coalesce(a.same_as_item_id, l.item_id) as option_key,
         min(regexp_replace(coalesce(t.item_name, l.item_name, l.item_id), '^.*:', '')) as label,
         sum(coalesce(l.qty, 1)) as qty,
         case when count(distinct public.doc_chain_side(l.description)) = 1
              then min(public.doc_chain_side(l.description)) end as side,
         sum(coalesce(l.amount, 0)) as amount,
         nullif(string_agg(distinct nullif(trim(l.description), ''), '; '), '') as detail,
         bool_or(coalesce(a.role = 'catl_supplied', false)) as catl_supplied
    from public.qb_doc_lines l
    left join public.doc_item_aliases a on a.item_id = l.item_id
    left join lateral (select t0.item_name from public.qb_doc_lines t0
                        where a.role = 'same_as' and t0.item_id = a.same_as_item_id limit 1) t on true
   where l.qb_type = p_type and l.qb_id = p_id
     and l.item_id is not null
     and coalesce(a.role, '') <> 'ignore'
   group by 1
$$;

create or replace function public.doc_chain_has_model(p_type text, p_id text)
returns boolean language sql stable set search_path = public as $$
  select exists (select 1 from public.qb_doc_lines l where l.qb_type = p_type and l.qb_id = p_id and l.item_name ~* 'Model')
$$;

create or replace function public.doc_chain_ordered_keys()
returns table (option_key text)
language sql stable set search_path = public as $$
  select distinct coalesce(a.same_as_item_id, l.item_id)
    from public.qb_doc_lines l
    left join public.doc_item_aliases a on a.item_id = l.item_id
   where l.qb_type in ('PurchaseOrder', 'Bill') and l.item_id is not null and coalesce(a.role, '') <> 'ignore'
$$;

create or replace function public.doc_chain_compare(
  a_type text, a_id text, b_type text, b_id text,
  a_word text, b_word text, p_prices boolean, p_skip_catl_addons boolean)
returns jsonb language plpgsql stable set search_path = public as $$
declare
  out jsonb := '[]'::jsonb;
  r record;
  ordered text[];
  stk boolean;
  money text := 'FM999,999,990.00';
begin
  if p_skip_catl_addons then
    ordered := (select coalesce(array_agg(option_key), '{}') from public.doc_chain_ordered_keys());
  end if;
  for r in
    select coalesce(x.option_key, y.option_key) k, coalesce(x.label, y.label) label,
           x.qty aq, y.qty bq, x.side aside, y.side bside, x.amount aamt, y.amount bamt, x.detail adet, y.detail bdet,
           coalesce(x.catl_supplied, false) or coalesce(y.catl_supplied, false) cs
      from public.doc_chain_lines(a_type, a_id) x
      full join public.doc_chain_lines(b_type, b_id) y on y.option_key = x.option_key
     order by coalesce(x.label, y.label)
  loop
    stk := exists (select 1 from public.doc_stock_items si where si.item_id = r.k);
    if p_skip_catl_addons and stk and (r.aq is null or r.bq is null) then
      out := out || jsonb_build_object('kind', 'stock', 'option', r.label, 'counts', false, 'a_qty', r.aq, 'b_qty', r.bq,
        'text', r.label || ': ' || case when r.bq is null then lower(a_word) || ', not ' || lower(b_word)
                                        else lower(b_word) || ', not ' || lower(a_word) end
          || ' (pumps are sometimes ordered for stock)');
    elsif r.bq is null then
      if p_skip_catl_addons and (r.cs or not (r.k = any(ordered))) then
        out := out || jsonb_build_object('kind', 'catl_addon', 'option', r.label, 'counts', false, 'a_qty', r.aq,
          'text', r.label || ': ' || lower(a_word) || ', CATL supplies it (not ordered from the maker)');
      else
        out := out || jsonb_build_object('kind', 'only_a', 'option', r.label, 'counts', true, 'a_qty', r.aq, 'a_side', r.aside,
          'a_amount', r.aamt, 'text', a_word || ', not ' || lower(b_word) || ': ' || r.label
            || case when r.aq <> 1 then ' x' || trim(to_char(r.aq, 'FM999990.##')) else '' end
            || coalesce(' (' || r.adet || ')', ''));
      end if;
    elsif r.aq is null and p_skip_catl_addons and r.cs then
      out := out || jsonb_build_object('kind', 'catl_addon', 'option', r.label, 'counts', false, 'b_qty', r.bq,
        'text', r.label || ': ' || lower(b_word) || ', CATL supplies it (not ordered from the maker)');
    elsif r.aq is null then
      out := out || jsonb_build_object('kind', 'only_b', 'option', r.label, 'counts', true, 'b_qty', r.bq, 'b_side', r.bside,
        'b_amount', r.bamt, 'text', b_word || ', not ' || lower(a_word) || ': ' || r.label
          || case when r.bq <> 1 then ' x' || trim(to_char(r.bq, 'FM999990.##')) else '' end
          || coalesce(' (' || r.bdet || ')', ''));
    else
      if r.aq <> r.bq then
        out := out || jsonb_build_object('kind', 'qty', 'option', r.label, 'counts', true, 'a_qty', r.aq, 'b_qty', r.bq,
          'text', 'Quantity: ' || r.label || ' ' || lower(a_word) || ' ' || trim(to_char(r.aq, 'FM999990.##'))
            || ', ' || lower(b_word) || ' ' || trim(to_char(r.bq, 'FM999990.##')));
      end if;
      if r.aside is not null and r.bside is not null and r.aside <> r.bside then
        out := out || jsonb_build_object('kind', 'side', 'option', r.label, 'counts', true, 'a_side', r.aside, 'b_side', r.bside,
          'text', 'Side: ' || r.label || ' ' || lower(a_word) || ' ' || r.aside || ', ' || lower(b_word) || ' ' || r.bside);
      end if;
      if p_prices and abs(coalesce(r.aamt, 0) - coalesce(r.bamt, 0)) >= 1.00 then
        out := out || jsonb_build_object('kind', 'price', 'option', r.label, 'counts', true, 'a_amount', r.aamt, 'b_amount', r.bamt,
          'text', 'Price: ' || r.label || ' ' || lower(a_word) || ' $' || to_char(r.aamt, money)
            || ', ' || lower(b_word) || ' $' || to_char(r.bamt, money));
      end if;
    end if;
  end loop;
  return out;
end $$;

create table if not exists public.doc_chain_units (
  order_id uuid primary key references public.orders(id),
  est_qb_id text, est_doc_number text, est_how text,
  po_qb_id text, po_doc_number text,
  bill_qb_id text, bill_doc_number text,
  inv_qb_id text, inv_doc_number text, inv_type text, inv_how text, inv_paid boolean,
  status text not null check (status in ('clean', 'differences', 'incomplete', 'no_papers')),
  differences jsonb not null default '[]'::jsonb,
  missing text[] not null default '{}',
  computed_at timestamptz not null default now()
);
alter table public.doc_chain_units enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'doc_chain_units' and policyname = 'doc_chain_units_staff_read') then
    create policy doc_chain_units_staff_read on public.doc_chain_units for select to authenticated using ((select public.is_staff()));
  end if;
end $$;

create or replace function public.doc_chain_fill_slot(
  p_order uuid, p_slot text, p_doc public.qb_docs, p_against text, p_diffs jsonb, p_forced_status text)
returns void language plpgsql set search_path = public as $$
declare
  counting jsonb;
  st text;
  notes text;
  lines jsonb;
begin
  counting := (select coalesce(jsonb_agg(e), '[]'::jsonb)
    from jsonb_array_elements(coalesce(p_diffs, '[]'::jsonb)) e where (e->>'counts')::boolean);
  notes := (select string_agg(e->>'text', E'\n') from jsonb_array_elements(coalesce(p_diffs, '[]'::jsonb)) e);

  if p_doc.qb_id is null then
    update public.order_document_slots s set
        is_filled = false, filled_at = null, qb_doc_id = null, qb_doc_number = null, line_items = '[]'::jsonb, base_model = null,
        subtotal = null, total_amount = null,
        parsed_by = case when jsonb_array_length(counting) > 0 then 'doc_chain_qb' end,
        comparison_status = case when jsonb_array_length(counting) > 0 then 'mismatch' end,
        comparison_results = case when jsonb_array_length(counting) > 0 then p_diffs end,
        comparison_notes = case when jsonb_array_length(counting) > 0 then notes end,
        compared_against_slot = null,
        last_compared_at = case when jsonb_array_length(counting) > 0 then now() end,
        updated_at = now()
     where s.order_id = p_order and s.slot_type = p_slot
       and (s.parsed_by = 'doc_chain_qb' or (s.parsed_by is null and not coalesce(s.is_filled, false) and s.document_id is null))
       and (s.parsed_by is not null or jsonb_array_length(counting) > 0);
    return;
  end if;

  lines := (select coalesce(jsonb_agg(jsonb_build_object('option', x.label, 'qty', x.qty, 'side', x.side, 'amount', x.amount,
                                               'detail', x.detail, 'key', x.option_key) order by x.amount desc nulls last), '[]'::jsonb)
    from public.doc_chain_lines(p_doc.qb_type, p_doc.qb_id) x);
  st := coalesce(p_forced_status, case when jsonb_array_length(counting) > 0 then 'mismatch' else 'match' end);

  update public.order_document_slots s set
      is_filled = true, filled_at = coalesce(s.filled_at, now()), qb_doc_id = p_doc.qb_id, qb_doc_number = p_doc.doc_number,
      line_items = lines, base_model = lines->0->>'option', subtotal = p_doc.total, total_amount = p_doc.total,
      parsed_by = 'doc_chain_qb', parse_confidence = 1,
      comparison_status = st, comparison_results = coalesce(p_diffs, '[]'::jsonb),
      comparison_notes = coalesce(notes, case when p_against is null then null else 'Agrees, option by option.' end),
      compared_against_slot = p_against, last_compared_at = now(), updated_at = now()
   where s.order_id = p_order and s.slot_type = p_slot
     and (s.parsed_by = 'doc_chain_qb' or (s.parsed_by is null and not coalesce(s.is_filled, false) and s.document_id is null));
end $$;

create or replace function public.doc_chain_qb_run()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  u record;
  po public.qb_docs; bill public.qb_docs; inv public.qb_docs; est public.qb_docs;
  est_how text; inv_how text; main_key text;
  d_est jsonb; d_bill jsonb; d_inv jsonb; d_other jsonb;
  all_diffs jsonb; miss text[]; st text;
  n_units int := 0; n_clean int := 0; n_diff int := 0; n_incomplete int := 0; n_none int := 0;
  mism_ids text;
  alert_note text := '';
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;

  for u in
    select o.id, o.contract_number, o.moly_contract_number, o.qb_po_id, coalesce(o.is_slot, false) is_slot,
           nullif(upper(trim(o.serial_number)), '') k_serial,
           nullif(regexp_replace(coalesce(o.catl_number, ''), '\D', '', 'g'), '') k_catl,
           coalesce(o.contract_number, o.moly_contract_number) k_contract,
           c.qb_customer_id cust_qb, c.name cust_name, o.customer_name
      from public.orders o left join public.customers c on c.id = o.customer_id
     where o.archived_at is null
  loop
    n_units := n_units + 1;
    po := null; bill := null; inv := null; est := null; est_how := null; inv_how := null; main_key := null;
    d_est := '[]'; d_bill := '[]'; d_inv := '[]'; d_other := '[]'; miss := '{}';

    po := (select q from public.qb_docs q
     where q.qb_type = 'PurchaseOrder'
       and ((u.qb_po_id is not null and q.qb_id = u.qb_po_id) or (u.k_contract is not null and q.doc_number = u.k_contract))
     order by (q.qb_id = u.qb_po_id) desc nulls last, q.txn_date desc limit 1);

    if po.qb_id is not null then
      bill := (select q from public.qb_docs q
       where q.qb_type = 'Bill' and q.linked_txns @> jsonb_build_array(jsonb_build_object('type', 'PurchaseOrder', 'id', po.qb_id))
       order by q.txn_date desc limit 1);
    end if;
    if bill.qb_id is null and u.k_contract is not null then
      bill := (select q from public.qb_docs q
       where q.qb_type = 'Bill' and q.doc_number = u.k_contract order by q.txn_date desc limit 1);
    end if;

    inv := (select q from public.qb_docs q
     where q.qb_type in ('Invoice', 'SalesReceipt')
       and ((u.k_serial is not null and u.k_serial = any(q.keys_serial)) or (u.k_catl is not null and u.k_catl = any(q.keys_catl)))
     order by q.txn_date desc limit 1);
    if inv.qb_id is not null then inv_how := 'serial or CATL number on the invoice'; end if;
    if inv.qb_id is null and u.k_contract is not null then
      inv := (select q from public.qb_docs q
       where q.qb_type in ('Invoice', 'SalesReceipt') and u.k_contract = any(q.keys_contract)
         and ((u.cust_qb is not null and q.party_id = u.cust_qb)
              or public.doc_chain_names_agree(q.party_name, u.cust_name) or public.doc_chain_names_agree(q.party_name, u.customer_name))
       order by q.txn_date desc limit 1);
      if inv.qb_id is not null then inv_how := 'contract number on the invoice, same customer'; end if;
    end if;

    if inv.qb_id is not null then
      est := (select q from public.qb_docs q
       where q.qb_type = 'Estimate' and q.linked_txns @> jsonb_build_array(jsonb_build_object('type', inv.qb_type, 'id', inv.qb_id))
       order by q.txn_date desc limit 1);
      if est.qb_id is null then
        est := (select q from public.qb_docs q
         where q.qb_type = 'Estimate'
           and inv.linked_txns @> jsonb_build_array(jsonb_build_object('type', 'Estimate', 'id', q.qb_id))
         order by q.txn_date desc limit 1);
      end if;
      if est.qb_id is not null then est_how := 'QuickBooks converted it to the invoice'; end if;
    end if;
    if est.qb_id is null then
      est := (select q from public.qb_docs q
       where q.qb_type = 'Estimate'
         and ((u.k_serial is not null and u.k_serial = any(q.keys_serial)) or (u.k_catl is not null and u.k_catl = any(q.keys_catl))
              or (u.k_contract is not null and u.k_contract = any(q.keys_contract)))
         and ((u.cust_qb is not null and q.party_id = u.cust_qb)
              or public.doc_chain_names_agree(q.party_name, u.cust_name) or public.doc_chain_names_agree(q.party_name, u.customer_name))
       order by q.txn_date desc limit 1);
      if est.qb_id is not null then est_how := 'serial, CATL or contract number on the estimate, same customer'; end if;
    end if;
    if est.qb_id is null and po.qb_id is not null then
      main_key := (select x.option_key from public.doc_chain_lines('PurchaseOrder', po.qb_id) x order by x.amount desc nulls last limit 1);
      if main_key is not null then
        est := (select q from public.qb_docs q
         where q.qb_type = 'Estimate'
           and coalesce(q.txn_status, '') not in ('Rejected', 'Closed')
           and q.txn_date between po.txn_date - 400 and po.txn_date + 400
           and ((u.cust_qb is not null and q.party_id = u.cust_qb)
                or public.doc_chain_names_agree(q.party_name, u.cust_name) or public.doc_chain_names_agree(q.party_name, u.customer_name))
           and exists (select 1 from public.doc_chain_lines('Estimate', q.qb_id) e where e.option_key = main_key)
         order by (q.txn_status in ('Accepted', 'Converted')) desc nulls last, q.txn_date desc limit 1);
        if est.qb_id is not null then est_how := 'same customer, same main item as the PO'; end if;
      end if;
    end if;
    if inv.qb_id is null and est.qb_id is not null then
      inv := (select q from public.qb_docs q
       where q.qb_type in ('Invoice', 'SalesReceipt')
         and est.linked_txns @> jsonb_build_array(jsonb_build_object('type', q.qb_type, 'id', q.qb_id))
       order by q.txn_date desc limit 1);
      if inv.qb_id is not null then inv_how := 'QuickBooks made it from the estimate'; end if;
    end if;

    d_other := (select coalesce(jsonb_agg(jsonb_build_object('kind', 'other_customer', 'option', null, 'counts', true,
             'doc', q.qb_type || ' ' || coalesce(q.doc_number, q.qb_id),
             'text', case q.qb_type when 'Estimate' then 'Estimate ' when 'Invoice' then 'Invoice ' else 'Sales receipt ' end
               || coalesce(q.doc_number, q.qb_id) || ' is to ' || coalesce(q.party_name, '?')
               || ' but carries this unit''s ' || case when u.k_serial = any(q.keys_serial) then 'serial ' || u.k_serial
                                                       when u.k_catl = any(q.keys_catl) then 'CATL number ' || u.k_catl
                                                       else 'contract number ' || u.k_contract end
               || '; the unit says ' || coalesce(u.cust_name, u.customer_name, 'no customer'))
             order by q.txn_date), '[]'::jsonb)
      from public.qb_docs q
     where q.qb_type in ('Estimate', 'Invoice', 'SalesReceipt')
       and q.qb_id is distinct from est.qb_id and q.qb_id is distinct from inv.qb_id
       and ((u.k_serial is not null and u.k_serial = any(q.keys_serial)) or (u.k_catl is not null and u.k_catl = any(q.keys_catl))
            or (u.k_contract is not null and u.k_contract = any(q.keys_contract)))
       and not ((u.cust_qb is not null and q.party_id = u.cust_qb)
                or public.doc_chain_names_agree(q.party_name, u.cust_name) or public.doc_chain_names_agree(q.party_name, u.customer_name)));
    if inv.qb_id is not null and not ((u.cust_qb is not null and inv.party_id = u.cust_qb)
         or public.doc_chain_names_agree(inv.party_name, u.cust_name) or public.doc_chain_names_agree(inv.party_name, u.customer_name)) then
      d_other := d_other || jsonb_build_array(jsonb_build_object('kind', 'other_customer', 'counts', true,
        'doc', inv.qb_type || ' ' || coalesce(inv.doc_number, inv.qb_id),
        'text', 'Invoice ' || coalesce(inv.doc_number, inv.qb_id) || ' is to ' || coalesce(inv.party_name, '?')
          || '; the unit says ' || coalesce(u.cust_name, u.customer_name, 'no customer')));
    end if;

    if est.qb_id is not null and po.qb_id is not null then
      if u.is_slot then
        d_est := jsonb_build_array(jsonb_build_object('kind', 'slot', 'counts', false,
          'text', 'Production slot: PO ' || coalesce(po.doc_number, po.qb_id) || ' has no build yet; the estimate is compared once Moly''s options land'));
      elsif public.doc_chain_has_model('Estimate', est.qb_id) and not public.doc_chain_has_model('PurchaseOrder', po.qb_id) then
        d_est := jsonb_build_array(jsonb_build_object('kind', 'partial_po', 'counts', false,
          'text', 'PO ' || coalesce(po.doc_number, po.qb_id) || ' orders add-ons only (no chute on it); the chute comes from stock or another order'));
      else
        d_est := public.doc_chain_compare('Estimate', est.qb_id, 'PurchaseOrder', po.qb_id, 'Sold', 'Ordered', false, true);
      end if;
    end if;
    if po.qb_id is not null and bill.qb_id is not null then
      d_bill := public.doc_chain_compare('PurchaseOrder', po.qb_id, 'Bill', bill.qb_id, 'Ordered', 'Billed', true, false);
    end if;
    if inv.qb_id is not null and est.qb_id is not null
       and public.doc_chain_has_model('Estimate', est.qb_id) and not public.doc_chain_has_model(inv.qb_type, inv.qb_id) then
      d_inv := jsonb_build_array(jsonb_build_object('kind', 'partial_invoice', 'counts', false,
        'text', 'Invoice ' || coalesce(inv.doc_number, inv.qb_id) || ' is a partial bill (no chute on it: freight or deposit)'));
    elsif inv.qb_id is not null and est.qb_id is not null then
      d_inv := public.doc_chain_compare('Estimate', est.qb_id, inv.qb_type, inv.qb_id, 'Quoted', 'Invoiced', true, false);
    elsif inv.qb_id is not null and po.qb_id is not null then
      d_inv := public.doc_chain_compare(inv.qb_type, inv.qb_id, 'PurchaseOrder', po.qb_id, 'Invoiced', 'Ordered', false, true);
    end if;

    if est.qb_id is null then miss := array_append(miss, 'estimate'); end if;
    if po.qb_id is null then miss := array_append(miss, 'our PO'); end if;
    if bill.qb_id is null then miss := array_append(miss, 'Moly bill'); end if;
    if inv.qb_id is null then miss := array_append(miss, 'invoice'); end if;

    all_diffs := d_other || d_est || d_bill || d_inv;
    st := case
      when exists (select 1 from jsonb_array_elements(all_diffs) e where (e->>'counts')::boolean) then 'differences'
      when est.qb_id is null and po.qb_id is null and bill.qb_id is null and inv.qb_id is null then 'no_papers'
      when cardinality(miss) > 0 then 'incomplete'
      else 'clean' end;
    case st when 'clean' then n_clean := n_clean + 1; when 'differences' then n_diff := n_diff + 1;
            when 'incomplete' then n_incomplete := n_incomplete + 1; else n_none := n_none + 1; end case;

    insert into public.doc_chain_units as t (order_id, est_qb_id, est_doc_number, est_how, po_qb_id, po_doc_number,
        bill_qb_id, bill_doc_number, inv_qb_id, inv_doc_number, inv_type, inv_how, inv_paid, status, differences, missing, computed_at)
    values (u.id, est.qb_id, est.doc_number, est_how, po.qb_id, po.doc_number, bill.qb_id, bill.doc_number,
        inv.qb_id, inv.doc_number, inv.qb_type, inv_how,
        case when inv.qb_id is null then null when inv.qb_type = 'SalesReceipt' then true else coalesce(inv.balance, 1) = 0 end,
        st, all_diffs, miss, now())
    on conflict (order_id) do update set est_qb_id = excluded.est_qb_id, est_doc_number = excluded.est_doc_number,
        est_how = excluded.est_how, po_qb_id = excluded.po_qb_id, po_doc_number = excluded.po_doc_number,
        bill_qb_id = excluded.bill_qb_id, bill_doc_number = excluded.bill_doc_number, inv_qb_id = excluded.inv_qb_id,
        inv_doc_number = excluded.inv_doc_number, inv_type = excluded.inv_type, inv_how = excluded.inv_how,
        inv_paid = excluded.inv_paid, status = excluded.status, differences = excluded.differences,
        missing = excluded.missing, computed_at = excluded.computed_at;

    perform public.doc_chain_fill_slot(u.id, 'catl_estimate', est, 'catl_purchase_order', d_other || d_est,
      case when est.qb_id is null and jsonb_array_length(d_other) = 0 then null
           when (po.qb_id is null or u.is_slot) and jsonb_array_length(d_other) = 0 then 'pending' end);
    perform public.doc_chain_fill_slot(u.id, 'catl_purchase_order', po, null, '[]'::jsonb, null);
    perform public.doc_chain_fill_slot(u.id, 'qb_bill', bill, 'catl_purchase_order', d_bill, null);
    perform public.doc_chain_fill_slot(u.id, 'catl_customer_invoice', inv,
      case when est.qb_id is not null then 'catl_estimate' else 'catl_purchase_order' end, d_inv, null);
  end loop;

  mism_ids := (select string_agg(t.order_id::text, ',' order by t.order_id) from public.doc_chain_units t
    join public.orders o on o.id = t.order_id where o.archived_at is null and t.status = 'differences');
  if mism_ids is not null then
    begin
      insert into public.hub_alerts (kind, source_id, title, detail, link)
      values ('doc_chain', 'doc_chain:' || md5(mism_ids), n_diff || ' units have paperwork that doesn''t agree',
              'Estimate, our PO, Moly''s bill and the invoice were compared option by option. Open Inventory > Needs a look.',
              '/inventory?view=look')
      on conflict (kind, source_id) do nothing;
    exception when check_violation then
      alert_note := ' (alert bar off: alert kind doc_chain not enabled yet)';
    end;
  end if;

  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, last_ok_at, failing_since)
  values ('doc-chain-qb', 'Document chain (QuickBooks half)', true,
          n_units || ' units: ' || n_clean || ' clean, ' || n_diff || ' with differences, ' || n_incomplete || ' missing a paper' || alert_note,
          null, now(), now(), null)
  on conflict (check_key) do update set ok = true, label = excluded.label, detail = excluded.detail, how_to_fix = null,
      last_checked_at = now(), last_ok_at = now(), failing_since = null;

  return jsonb_build_object('units', n_units, 'clean', n_clean, 'differences', n_diff, 'incomplete', n_incomplete, 'no_papers', n_none);
exception when others then
  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, failing_since)
  values ('doc-chain-qb', 'Document chain (QuickBooks half)', false, 'BROKEN: ' || sqlerrm,
          'Run select doc_chain_qb_run(); in the SQL editor to see the error.', now(), now())
  on conflict (check_key) do update set ok = false, detail = excluded.detail, how_to_fix = excluded.how_to_fix,
      last_checked_at = now(), failing_since = coalesce(public.robot_heartbeats.failing_since, now());
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

do $$ begin
  if not exists (select 1 from cron.job where jobname = 'doc-chain-qb-hourly') then
    perform cron.schedule('doc-chain-qb-hourly', '41 * * * *', 'select public.doc_chain_qb_run()');
  end if;
end $$;

create or replace function public.hub_robot_problems()
returns setof text language sql stable security definer set search_path to 'public' as $function$
  select b.label || ': ' || case when not b.ok then b.detail else 'last ran ' || to_char(b.last_checked_at at time zone 'America/Denver', 'Mon DD, HH12:MI AM') end
    from public.robot_heartbeats b
    join (values ('lead-auto-status', interval '45 minutes'), ('qb-estimate-status', interval '45 minutes'),
                 ('catalog-qb-check', interval '36 hours'), ('doc-chain-qb', interval '90 minutes')) w(k, late)
      on w.k = b.check_key
   where not b.ok or b.last_checked_at < now() - w.late
  union all
  select k || ': no heartbeat at all'
    from (values ('lead-auto-status'), ('qb-estimate-status'), ('catalog-qb-check'), ('doc-chain-qb')) w(k)
   where not exists (select 1 from public.robot_heartbeats b where b.check_key = w.k)
$function$;
