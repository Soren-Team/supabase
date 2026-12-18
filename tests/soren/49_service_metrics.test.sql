-- Delivery 4: `soren.service_metrics`, the per-service aggregates table.
-- Members of one Organization read only their own rows; `anon` and
-- `authenticated` never write (the platform role does); the upsert key updates
-- instead of duplicating; every column check rejects its bad value; expired
-- monthly partitions drop whole (45-day retention).
begin;
\ir ../helpers/tenancy.psql

select tests.create_user('00000000-0000-4000-8000-00000047a001', 'ana@acme.test');
select tests.create_user('00000000-0000-4000-8000-00000047b001', 'bia@varejo.test');
select tests.create_tenant('00000000-0000-4000-8000-0000004700a1', 'acme-47');
select tests.create_tenant('00000000-0000-4000-8000-0000004700b1', 'varejo-47');
select tests.add_member('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-00000047a001', 'analyst');
select tests.add_member('00000000-0000-4000-8000-0000004700b1', '00000000-0000-4000-8000-00000047b001', 'owner');

insert into soren.integrations (id, tenant_id, name, environment, source_system, target_system) values
  ('00000000-0000-4000-8000-0000004701a1', '00000000-0000-4000-8000-0000004700a1', 'Pedidos', 'prd', 'sap', 'gcp'),
  ('00000000-0000-4000-8000-0000004701b1', '00000000-0000-4000-8000-0000004700b1', 'Pedidos', 'prd', 'sap', 'gcp');
insert into soren.connectors (id, tenant_id, integration_id, provider, name) values
  ('00000000-0000-4000-8000-0000004702a1', '00000000-0000-4000-8000-0000004700a1',
   '00000000-0000-4000-8000-0000004701a1', 'gcp', 'Cloud Logging'),
  ('00000000-0000-4000-8000-0000004702b1', '00000000-0000-4000-8000-0000004700b1',
   '00000000-0000-4000-8000-0000004701b1', 'gcp', 'Cloud Logging');

select plan(34);

select is(
  to_regclass('soren.service_metrics') is not null, true,
  'the aggregates table exists'
);
select is(
  (select relrowsecurity from pg_class where oid = 'soren.service_metrics'::regclass), true,
  'RLS is on'
);
select policies_are('soren', 'service_metrics', array['service_metrics_select']);
select is(
  has_table_privilege('authenticated', 'soren.service_metrics', 'SELECT'), true,
  'members read the aggregates'
);
select is(
  has_table_privilege('authenticated', 'soren.service_metrics', 'INSERT')
  or has_table_privilege('authenticated', 'soren.service_metrics', 'UPDATE')
  or has_table_privilege('authenticated', 'soren.service_metrics', 'DELETE'),
  false, 'authenticated has no write grant'
);
select is(
  has_table_privilege('anon', 'soren.service_metrics', 'SELECT'), false, 'anon reads nothing'
);

-- The platform role (service_role) writes: one window per tenant.
select set_config('role', 'service_role', true);
insert into soren.service_metrics
  (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds,
   source, request_count, error_count, timeout_count, latency_p50_ms, latency_p95_ms)
values
  ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
   '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'orders-api', '2026-12-17T14:00:00Z',
   300, 'monitoring', 1200, 6, 2, 42.5, 190.0),
  ('00000000-0000-4000-8000-0000004700b1', '00000000-0000-4000-8000-0000004701b1',
   '00000000-0000-4000-8000-0000004702b1', 'pubsub', 'billing-sub', '2026-12-17T14:00:00Z',
   300, 'monitoring', 800, null, null, null, null);
select set_config('request.jwt.claims', '', true);
reset role;

-- anon and authenticated cannot write.
select tests.authenticate_as_anon();
select throws_ok(
  $$insert into soren.service_metrics
    (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds,
     source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'anon-api', '2026-12-17T14:00:00Z', 300,
    'monitoring')$$,
  '42501', null, 'anon cannot write'
);
select set_config('request.jwt.claims', '', true);
reset role;
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000047a001', '00000000-0000-4000-8000-0000004700a1', 'analyst'
);
select throws_ok(
  $$insert into soren.service_metrics
    (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds,
     source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'member-api', '2026-12-17T14:00:00Z',
    300, 'monitoring')$$,
  '42501', null, 'authenticated cannot write'
);
select throws_ok(
  $$update soren.service_metrics set request_count = 0 where service = 'billing-sub'$$,
  '42501', null, 'authenticated cannot update'
);
select throws_ok(
  $$delete from soren.service_metrics where service = 'billing-sub'$$,
  '42501', null, 'authenticated cannot delete'
);
select set_config('request.jwt.claims', '', true);
reset role;
select is(
  (select count(*)::int from soren.service_metrics), 2,
  'anon and authenticated wrote nothing: only the two platform rows exist'
);

-- Isolation between the two tenants.
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000047a001', '00000000-0000-4000-8000-0000004700a1', 'analyst'
);
select results_eq(
  'select service from soren.service_metrics',
  $$values ('orders-api'::text)$$,
  'Acme sees only its own service'
);
select set_config('request.jwt.claims', '', true);
reset role;
select tests.authenticate_as(
  '00000000-0000-4000-8000-00000047b001', '00000000-0000-4000-8000-0000004700b1', 'owner'
);
select results_eq(
  'select service from soren.service_metrics',
  $$values ('billing-sub'::text)$$,
  'Varejo sees only its own service'
);
select set_config('request.jwt.claims', '', true);
reset role;

-- Upsert on the same key updates instead of duplicating (the writer's SQL).
select set_config('role', 'service_role', true);
insert into soren.service_metrics
  (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds,
   source, request_count, error_count)
values
  ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
   '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'orders-api', '2026-12-17T14:00:00Z',
   300, 'monitoring', 1250, 7)
on conflict (connector_id, app_type, service, bucket_start, bucket_seconds, source)
do update set request_count = excluded.request_count, error_count = excluded.error_count;
select is(
  (select count(*)::int from soren.service_metrics), 2, 'the same key upserted adds no row'
);
select is(
  (select request_count::int from soren.service_metrics where service = 'orders-api'), 1250,
  'the upsert overwrote the counters'
);
-- A different window or bucket size is a different key: a new row.
insert into soren.service_metrics
  (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds, source)
values
  ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
   '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'orders-api', '2026-12-17T14:05:00Z', 300,
   'monitoring');
insert into soren.service_metrics
  (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds, source)
values
  ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
   '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'orders-api', '2026-12-17T14:00:00Z', 60,
   'monitoring');
select is(
  (select count(*)::int from soren.service_metrics), 4,
  'a different window or bucket size is a different key'
);
select set_config('request.jwt.claims', '', true);
reset role;

-- Each check rejects its bad value.
select set_config('role', 'service_role', true);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'bigquery', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring')$$,
  '23514', null, 'an app type outside the map is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 600,
    'monitoring')$$,
  '23514', null, 'a bucket size outside the allowed windows is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'cloud_trace')$$,
  '23514', null, 'a source that is neither logging nor monitoring is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, request_count)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -1)$$,
  '23514', null, 'a negative request count is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, error_count)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -1)$$,
  '23514', null, 'a negative error count is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, timeout_count)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -1)$$,
  '23514', null, 'a negative timeout count is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, latency_p50_ms)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -0.5)$$,
  '23514', null, 'a negative p50 latency is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, latency_p95_ms)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -0.5)$$,
  '23514', null, 'a negative p95 latency is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, undelivered_messages)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'pubsub', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -1)$$,
  '23514', null, 'a negative undelivered message count is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source, oldest_unacked_seconds)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'pubsub', 'x', '2026-12-17T15:00:00Z', 300,
    'monitoring', -1)$$,
  '23514', null, 'a negative oldest unacked age is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', ' ', '2026-12-17T15:00:00Z', 300,
    'monitoring')$$,
  '23514', null, 'an empty service name is refused'
);
select throws_ok(
  $$insert into soren.service_metrics (tenant_id, integration_id, connector_id, app_type, service,
    bucket_start, bucket_seconds, source)
    values ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
    '00000000-0000-4000-8000-0000004702a1', 'cloud_run', repeat('s', 129),
    '2026-12-17T15:00:00Z', 300, 'monitoring')$$,
  '23514', null, 'a service name longer than 128 characters is refused'
);
select set_config('request.jwt.claims', '', true);
reset role;

-- Retention: the ensure helper creates the month partition (idempotently), and
-- `drop_expired_partitions` drops an expired service_metrics partition whole.
select has_function('soren', 'ensure_service_metric_partition', array['date']);
select is(
  soren.ensure_service_metric_partition('2026-10-15'), 'service_metrics_2026_10',
  'the helper creates the month partition'
);
select is(
  soren.ensure_service_metric_partition('2026-10-20'), 'service_metrics_2026_10',
  'the helper is idempotent'
);
select set_config('role', 'service_role', true);
insert into soren.service_metrics
  (tenant_id, integration_id, connector_id, app_type, service, bucket_start, bucket_seconds, source)
values
  ('00000000-0000-4000-8000-0000004700a1', '00000000-0000-4000-8000-0000004701a1',
   '00000000-0000-4000-8000-0000004702a1', 'cloud_run', 'old-api', '2026-10-15T14:00:00Z', 300,
   'monitoring');
select set_config('request.jwt.claims', '', true);
reset role;
select is(
  'service_metrics_2026_10' = any (soren.drop_expired_partitions()), true,
  'drop_expired_partitions drops the expired aggregates partition (45 days)'
);
select is(
  to_regclass('soren.service_metrics_2026_10') is null, true,
  'the dropped partition is gone'
);
select is(
  (select count(*)::int from soren.service_metrics where service = 'old-api'), 0,
  'the expired rows went away with the partition'
);

select * from finish();
rollback;
