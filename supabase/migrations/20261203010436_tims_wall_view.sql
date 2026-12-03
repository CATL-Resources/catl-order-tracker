-- TITLE: Tim's Wall in the Hub (2 Dec 2026)
-- Already applied to project CRLE with the Supabase MCP (version 20261203010436); this file is the record.
-- One row per unit with every column on Tim's Notion view "Tim's Wall", same filter (hides Equip Completed / SOLD /
-- Transaction Complete), so the Hub Inventory screen can show exactly what Tim sees in Notion.
-- Customer: the linked QuickBooks customer when there is one, otherwise the name typed in Notion.
-- Hub-only units (e.g. Moly slots loaded in the Hub, not yet in Notion) are included and marked in_notion = false.
create or replace view public.tims_wall as
select
  o.id as order_id,
  coalesce(o.contract_number, n.contract_number) as contract_number,
  coalesce(n.contract_name, o.contract_name) as contract_name,
  coalesce(n.serial_number, o.serial_number) as serial_number,
  coalesce(n.catl_number, o.catl_number) as catl_number,
  coalesce(c.name, n.customer) as customer,
  (c.id is not null) as customer_linked_to_qb,
  n.moly_dp, n.contract_signed,
  n.description,
  n.power_unit as ordered_with_power_unit_trailer,
  n.customer_mods as customer_catl_mods,
  coalesce(n.equip_location, string_to_array(o.equip_location, ', ')) as equip_location,
  n.equipment_status, n.transaction_status,
  coalesce(n.customer_location, o.customer_location) as customer_location,
  coalesce(n.manufacturer, m.name) as manufacturer,
  coalesce(n.delivery_instructions, o.delivery_instructions) as delivery_instructions,
  n.equipment_type as type,
  coalesce(n.est_completion, o.est_completion_date) as est_completion,
  coalesce(n.order_date, o.ordered_date) as order_date,
  n.truck,
  n.phone, n.email,
  (n.notion_id is not null) as in_notion,
  n.notion_url,
  o.qb_po_doc_number, o.status as hub_status,
  n.last_edited_notion
from public.orders o
full join public.notion_equipment n on n.order_id = o.id and n.is_active and not coalesce(n.removed_from_notion, false)
left join public.customers c on c.id = o.customer_id
left join public.manufacturers m on m.id = o.manufacturer_id
where (o.id is null or o.archived_at is null)
  and (n.notion_id is null or (n.is_active and not coalesce(n.removed_from_notion, false)))
  and not (coalesce(n.equipment_status, '{}') && array['Equip Completed','SOLD'])
  and not ('Transaction Complete' = any(coalesce(n.transaction_status, '{}')))
  and coalesce(n.contract_name, o.contract_name, '') !~* '(thru|contracts|^\d{5}\s*-\s*\d{5}$)';

alter view public.tims_wall set (security_invoker = true);
grant select on public.tims_wall to authenticated;
