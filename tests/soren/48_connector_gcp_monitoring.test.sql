-- Delivery 5: the connectors table accepts the `gcp_monitoring` provider
-- (RF16) and still refuses a provider outside the list. Nothing else changes.
begin;
\ir ../helpers/tenancy.psql
select plan(4);

select tests.create_tenant('00000000-0000-4000-8000-0000004800a1', 'acme-48');
insert into soren.integrations (id, tenant_id, name, environment, source_system, target_system)
values ('00000000-0000-4000-8000-0000004801a1', '00000000-0000-4000-8000-0000004800a1',
  'Pedidos', 'prd', 'sap', 'gcp');

-- The new provider is accepted.
insert into soren.connectors (id, tenant_id, integration_id, provider, name)
values ('00000000-0000-4000-8000-0000004802a1', '00000000-0000-4000-8000-0000004800a1',
  '00000000-0000-4000-8000-0000004801a1', 'gcp_monitoring', 'Cloud Monitoring');
select is(
  (select provider from soren.connectors
   where id = '00000000-0000-4000-8000-0000004802a1'), 'gcp_monitoring',
  'a connector of the gcp_monitoring provider is accepted'
);

-- The existing providers keep working.
insert into soren.connectors (id, tenant_id, integration_id, provider, name)
values ('00000000-0000-4000-8000-0000004802a2', '00000000-0000-4000-8000-0000004800a1',
  '00000000-0000-4000-8000-0000004801a1', 'gcp', 'Cloud Logging');
select is(
  (select count(*)::int from soren.connectors where tenant_id = '00000000-0000-4000-8000-0000004800a1'),
  2, 'the logging provider still creates connectors'
);

-- A provider outside the list is still refused.
select throws_ok(
  $$insert into soren.connectors (id, tenant_id, integration_id, provider, name)
    values ('00000000-0000-4000-8000-0000004802a3', '00000000-0000-4000-8000-0000004800a1',
    '00000000-0000-4000-8000-0000004801a1', 'azure_monitor', 'Nope')$$,
  '23514', null, 'a provider outside the list is refused'
);

select * from finish();
rollback;
