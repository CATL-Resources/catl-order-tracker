-- TITLE: Alert kind 'doc_chain' (document chain v2, step 1)
-- The Hub's alert bar only accepts a fixed list of kinds. This adds 'doc_chain' so the document chain job can raise
-- "N units have paperwork that doesn't agree". The check is swapped inside one transaction: the new list is the old list plus one.
alter table public.hub_alerts drop constraint if exists hub_alerts_kind_check;
alter table public.hub_alerts add constraint hub_alerts_kind_check
  check (kind = any (array['lead', 'estimate_accepted', 'estimate_declined', 'catalog_qb', 'doc_chain']));
