-- Delivery 6, part 1: the incident gains the `origin` column and the signal
-- snapshot gets its own table. Members read only their own tenant's signals;
-- `anon` and `authenticated` never write (the platform role does); every check
-- refuses its bad value; the signal row goes away with its incident.
begin;
\ir ../helpers/tenancy.psql

select tests.create_user('00000000-0000-4000-8000-00000050a001', 'ana@acme.test');
select tests.create_user('00000000-0000-4000-8000-00000050b001', 'bia@varejo.test');
select tests.create_tenant('00000000-0000-4000-8000-0000005000a1', 'acme-50');
select tests.create_tenant('00000000-0000-4000-8000-0000005000b1', 'varejo-50');
select tests.add_member('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-00000050a001', 'analyst');
select tests.add_member('00000000-0000-4000-8000-0000005000b1', '00000000-0000-4000-8000-00000050b001', 'owner');

insert into soren.integrations (id, tenant_id, name, environment, source_system, target_system) values
  ('00000000-0000-4000-8000-0000005001a1', '00000000-0000-4000-8000-0000005000a1', 'Pedidos', 'prd', 'sap', 'gcp'),
  ('00000000-0000-4000-8000-0000005001b1', '00000000-0000-4000-8000-0000005000b1', 'Pedidos', 'prd', 'sap', 'gcp');

-- Two signal incidents (execution_count 0, no incident_executions) and their snapshots.
insert into soren.incidents (id, tenant_id, integration_id, title, category, severity, rule_code,
  rule_version, first_seen_at, last_seen_at, origin)
values
  ('00000000-0000-4000-8000-0000005002a1', '00000000-0000-4000-8000-0000005000a1',
   '00000000-0000-4000-8000-0000005001a1', 'Lentidão · orders-api', 'SIGNAL_LATENCY', 'medium',
   'SIG-LATENCY', '1', '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', 'signal'),
  ('00000000-0000-4000-8000-0000005002b1', '00000000-0000-4000-8000-0000005000b1',
   '00000000-0000-4000-8000-0000005001b1', 'Lentidão · orders-api', 'SIGNAL_LATENCY', 'medium',
   'SIG-LATENCY', '1', '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', 'signal');
insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind, app_type,
  service, window_minutes, threshold, unit, observed, peak, first_breach_at, last_breach_at, series)
values
  ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a1',
   '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'orders-api', 10, 2000, 'ms',
   2100, 2400, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z',
   '[{"bucket_start": "2026-12-18T14:00:00Z", "latency_p95_ms": 2100}]'),
  ('00000000-0000-4000-8000-0000005000b1', '00000000-0000-4000-8000-0000005002b1',
   '00000000-0000-4000-8000-0000005001b1', 'latency', 'cloud_run', 'orders-api', 10, 2000, 'ms',
   2200, 2500, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z',
   '[{"bucket_start": "2026-12-18T14:00:00Z", "latency_p95_ms": 2200}]');

select plan(26);

select is(
  (select relrowsecurity from pg_class where oid = 'soren.incident_signals'::regclass), true,
  'RLS is on'
);
select policies_are('soren', 'incident_signals', array['incident_signals_select']);
select is(
  has_table_privilege('authenticated', 'soren.incident_signals', 'SELECT'), true,
  'members read the signal snapshots'
);
select is(
  has_table_privilege('authenticated', 'soren.incident_signals', 'INSERT')
  or has_table_privilege('authenticated', 'soren.incident_signals', 'UPDATE')
  or has_table_privilege('authenticated', 'soren.incident_signals', 'DELETE'),
  false, 'authenticated has no write grant'
);
select is(
  has_table_privilege('anon', 'soren.incident_signals', 'SELECT'), false, 'anon reads nothing'
);

-- An incident without an explicit origin is an executions incident (RF01).
insert into soren.incidents (id, tenant_id, integration_id, title, category, severity, rule_code,
  rule_version, first_seen_at, last_seen_at)
values ('00000000-0000-4000-8000-0000005002a2', '00000000-0000-4000-8000-0000005000a1',
  '00000000-0000-4000-8000-0000005001a1', 'Token expirado', 'auth', 'high', 'INT-001', '2026.10.1',
  '2026-12-18T14:00:00Z', '2026-12-18T14:05:00Z');
select is(
  (select origin from soren.incidents
   where id = '00000000-0000-4000-8000-0000005002a2'), 'executions',
  'an incident without origin stays an executions incident'
);
select throws_ok(
  $$insert into soren.incidents (id, tenant_id, integration_id, title, category, severity,
    rule_code, rule_version, first_seen_at, last_seen_at, origin)
    values ('00000000-0000-4000-8000-0000005002a3', '00000000-0000-4000-8000-0000005000a1',
    '00000000-0000-4000-8000-0000005001a1', 'X', 'auth', 'high', 'INT-001', '2026.10.1',
    '2026-12-18T14:00:00Z', '2026-12-18T14:05:00Z', 'manual')$$,
  '23514', null, 'an origin outside the two values is refused'
);

-- One signal per incident.
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a1',
    '00000000-0000-4000-8000-0000005001a1', 'errors', 'cloud_run', 'orders-api', 10, 5, 'percent',
    6, 7, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23505', null, 'a second signal for the same incident is refused'
);

-- Isolation between the two tenants.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000050a001', '00000000-0000-4000-8000-0000005000a1', 'analyst'
);
select results_eq(
  'select observed from soren.incident_signals',
  $$values (2100::numeric)$$,
  'Acme sees only its own signal snapshot'
);
select throws_ok(
  $$update soren.incident_signals set observed = 0$$, '42501', null,
  'authenticated cannot update the signal snapshot'
);
select throws_ok(
  $$delete from soren.incident_signals$$, '42501', null,
  'authenticated cannot delete the signal snapshot'
);
select tests.clear_authentication();
select tests.authenticate_as_anon();
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a1',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'anon-api', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '42501', null, 'anon cannot write'
);
select tests.clear_authentication();
select is(
  (select count(*)::int from soren.incident_signals), 2,
  'anon and authenticated wrote nothing'
);

-- Each check refuses its bad value.
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'queue_depth', 'cloud_run', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'a signal kind outside the list is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'bigquery', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'an app type outside the map is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 10, 1, 'minutes',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'a unit outside the list is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 0, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'a zero-minute window is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 1441, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'a window longer than 24 hours is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', repeat('s', 129), 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]')$$,
  '23514', null, 'a service name longer than 128 characters is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:10:00Z', '2026-12-18T14:00:00Z', '[]')$$,
  '23514', null, 'a last breach before the first one is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z',
    (select jsonb_agg(jsonb_build_object('v', g)) from generate_series(1, 145) g))$$,
  '23514', null, 'a series of 145 points is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '{"points": []}')$$,
  '23514', null, 'a series that is not an array is refused'
);
select throws_ok(
  $$insert into soren.incident_signals (tenant_id, incident_id, integration_id, signal_kind,
    app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
    last_breach_at, series)
    values ('00000000-0000-4000-8000-0000005000a1', '00000000-0000-4000-8000-0000005002a2',
    '00000000-0000-4000-8000-0000005001a1', 'latency', 'cloud_run', 'x', 10, 1, 'ms',
    1, 1, '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[1, 2]')$$,
  '23514', null, 'a series with points that are not objects is refused'
);

-- The reader functions that feed the data API and the webhook subject carry origin.
select is(
  (select soren.read_incident(n, i) ->> 'origin'
   from soren.incidents n
   join soren.integrations i on i.tenant_id = n.tenant_id and i.id = n.integration_id
   where n.id = '00000000-0000-4000-8000-0000005002a1'), 'signal',
  'read_incident carries origin'
);
select is(
  (select soren.incident_snapshot(n) ->> 'origin'
   from soren.incidents n where n.id = '00000000-0000-4000-8000-0000005002a1'), 'signal',
  'incident_snapshot carries origin'
);

-- The signal snapshot goes away with its incident.
delete from soren.incidents where id = '00000000-0000-4000-8000-0000005002b1';
select is(
  (select count(*)::int from soren.incident_signals
   where incident_id = '00000000-0000-4000-8000-0000005002b1'), 0,
  'deleting the incident cascades to its signal snapshot'
);

select * from finish();
rollback;
