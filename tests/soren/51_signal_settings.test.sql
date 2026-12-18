-- Delivery 6, part 2: per-integration signal thresholds. The tenant reads;
-- only Owner/Admin with MFA writes (the same rule as editing alert rules);
-- one row per integration and signal kind; `params` must be an object of at
-- most 2 KB.
begin;
\ir ../helpers/tenancy.psql

select tests.create_user('00000000-0000-4000-8000-00000051a001', 'ana@acme.test');
select tests.create_user('00000000-0000-4000-8000-00000051a002', 'caio@acme.test');
select tests.create_user('00000000-0000-4000-8000-00000051b001', 'bia@varejo.test');
select tests.create_tenant('00000000-0000-4000-8000-0000005100a1', 'acme-51');
select tests.create_tenant('00000000-0000-4000-8000-0000005100b1', 'varejo-51');
select tests.add_member('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-00000051a001', 'analyst');
select tests.add_member('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-00000051a002', 'admin');
select tests.add_member('00000000-0000-4000-8000-0000005100b1', '00000000-0000-4000-8000-00000051b001', 'owner');

insert into soren.integrations (id, tenant_id, name, environment, source_system, target_system) values
  ('00000000-0000-4000-8000-0000005101a1', '00000000-0000-4000-8000-0000005100a1', 'Pedidos', 'prd', 'sap', 'gcp'),
  ('00000000-0000-4000-8000-0000005101b1', '00000000-0000-4000-8000-0000005100b1', 'Pedidos', 'prd', 'sap', 'gcp');

select plan(15);

select is(
  (select relrowsecurity from pg_class where oid = 'soren.signal_settings'::regclass), true,
  'RLS is on'
);
select policies_are('soren', 'signal_settings',
  array['signal_settings_select', 'signal_settings_insert', 'signal_settings_update',
    'signal_settings_delete']);
select is(
  has_table_privilege('anon', 'soren.signal_settings', 'SELECT'), false, 'anon reads nothing'
);

-- The manager with MFA writes; the setting is one per integration and kind.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000051a002', '00000000-0000-4000-8000-0000005100a1', 'admin', 'aal2'
);
insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1', 'latency',
  true, '{"p95_ms": 3000}');
select throws_ok(
  $$insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
    values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1',
    'latency', true, '{"p95_ms": 4000}')$$,
  '23505', null, 'a second setting for the same integration and kind is refused'
);
select is(
  (select updated_by = '00000000-0000-4000-8000-00000051a002'::uuid from soren.signal_settings),
  true, 'the writer is recorded'
);

-- A manager without MFA cannot write (same rule as alert_rules).
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000051a002', '00000000-0000-4000-8000-0000005100a1', 'admin', 'aal1'
);
select throws_ok(
  $$insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
    values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1',
    'errors', true, '{"threshold_pct": 10}')$$,
  '42501', null, 'a manager without MFA cannot write'
);
select tests.clear_authentication();

-- A non-manager member cannot write but reads.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000051a001', '00000000-0000-4000-8000-0000005100a1', 'analyst'
);
select results_eq(
  'select params ->> ''p95_ms'' from soren.signal_settings',
  $$values ('3000'::text)$$,
  'the analyst reads the settings of its own Organization'
);
update soren.signal_settings set enabled = false;
select is(
  (select enabled from soren.signal_settings), true,
  'a non-manager cannot update (no row matches)'
);
delete from soren.signal_settings;
select is(
  (select count(*)::int from soren.signal_settings), 1,
  'a non-manager cannot delete (no row matches)'
);
select tests.clear_authentication();

-- Isolation: the other tenant sees nothing, and cannot reach A's row.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000051b001', '00000000-0000-4000-8000-0000005100b1', 'owner', 'aal2'
);
select is(
  (select count(*)::int from soren.signal_settings), 0,
  'the other Organization sees no setting'
);
update soren.signal_settings set enabled = false
  where integration_id = '00000000-0000-4000-8000-0000005101a1';
select tests.clear_authentication();
select is(
  (select enabled from soren.signal_settings
   where integration_id = '00000000-0000-4000-8000-0000005101a1'), true,
  'the other Organization cannot update A''s setting (no row matches)'
);

-- The shape checks: params must be an object of at most 2 KB, and the kind
-- must be one of the six signals.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000051a002', '00000000-0000-4000-8000-0000005100a1', 'admin', 'aal2'
);
select throws_ok(
  $$insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
    values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1',
    'timeout', true, '[3]')$$,
  '23514', null, 'params that are not an object are refused'
);
select throws_ok(
  $$insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
    values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1',
    'timeout', true, jsonb_build_object('pad', repeat('x', 2100)))$$,
  '23514', null, 'params larger than 2 KB are refused'
);
select throws_ok(
  $$insert into soren.signal_settings (tenant_id, integration_id, signal_kind, enabled, params)
    values ('00000000-0000-4000-8000-0000005100a1', '00000000-0000-4000-8000-0000005101a1',
    'queue_depth', true, '{}')$$,
  '23514', null, 'a signal kind outside the list is refused'
);
select tests.clear_authentication();

-- Deleting the integration cascades to its settings.
delete from soren.integrations where id = '00000000-0000-4000-8000-0000005101a1';
select is(
  (select count(*)::int from soren.signal_settings), 0,
  'deleting the integration cascades to its settings'
);

select * from finish();
rollback;
