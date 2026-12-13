-- TITLE: Document chain rules v3 (Chandy, 13 Dec 2026), applied live 13 Dec 2026 as doc_chain_qb_rules_v3
-- HD5T Load Cell System and TruTest S3 Indicator are bought from Tru-Test, not Moly. (Tru-Test Loadbar Setup IS from Moly: it
-- goes on the chute to hold the load cells, so it stays a Moly option.) Mobilizer lift and trailers are not from Moly.
-- 'catl_supplied' = sold to the customer, never on the Moly PO: listed on the card, never a difference against Moly's paperwork.
-- HD - Hydraulic Neck Extender is the heavy duty version of Hydraulic Neck Extender Bars: same option, same price
-- (estimates about $2,272 vs $2,242; Moly cost $1,765 vs $1,770).
insert into public.doc_item_aliases (item_id, role, same_as_item_id, note)
select x.item_id, x.role, x.same_as, x.note
  from (values
    ('1094', 'catl_supplied', null, 'HD5T Load Cell System: bought from Tru-Test, not Moly (Chandy 13 Dec 2026)'),
    ('1018', 'catl_supplied', null, 'TruTest S3 Indicator: bought from Tru-Test, not Moly (Chandy 13 Dec 2026)'),
    ('932',  'catl_supplied', null, 'Mobilizer Stat. Hyd Lift system: not from Moly (Chandy 13 Dec 2026)'),
    ('376',  'catl_supplied', null, 'Mobilizer Trailer - Standard Length: not from Moly (Chandy 13 Dec 2026)'),
    ('1560', 'catl_supplied', null, 'Mobilizer Trailer - Extended Length: not from Moly (Chandy 13 Dec 2026)'),
    ('1032', 'same_as', '313', 'HD - Hydraulic Neck Extender = Hydraulic Neck Extender Bars, heavy duty version, same price (Chandy 13 Dec 2026)')
  ) x(item_id, role, same_as, note)
 where exists (select 1 from public.qb_doc_lines l where l.item_id = x.item_id)
on conflict (item_id) do nothing;
