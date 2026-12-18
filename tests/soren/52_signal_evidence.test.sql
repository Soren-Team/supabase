-- Delivery 7: the diagnosis evidence accepts the `signal` kind, citing the
-- incident's `soren.incident_signals` row. Same tenant only (composite FK); at
-- most one reference per evidence row, now including `signal_id`; the other
-- kinds keep working.
begin;
\ir ../helpers/tenancy.psql

select tests.create_user('00000000-0000-4000-8000-00000052a001', 'ana@acme.test');
select tests.create_tenant('00000000-0000-4000-8000-0000005200a1', 'acme-52');
select tests.create_tenant('00000000-0000-4000-8000-0000005200b1', 'varejo-52');
select tests.add_member('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-00000052a001', 'analyst');

insert into soren.integrations (id, tenant_id, name, environment, source_system, target_system) values
  ('00000000-0000-4000-8000-0000005201a1', '00000000-0000-4000-8000-0000005200a1', 'Pedidos', 'prd', 'sap', 'gcp'),
  ('00000000-0000-4000-8000-0000005201b1', '00000000-0000-4000-8000-0000005200b1', 'Pedidos', 'prd', 'sap', 'gcp');
insert into soren.incidents (id, tenant_id, integration_id, title, category, severity, rule_code,
  rule_version, first_seen_at, last_seen_at, origin)
values
  ('00000000-0000-4000-8000-0000005202a1', '00000000-0000-4000-8000-0000005200a1',
   '00000000-0000-4000-8000-0000005201a1', 'Lentidão · orders-api', 'SIGNAL_LATENCY', 'medium',
   'SIG-LATENCY', '1', '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', 'signal'),
  ('00000000-0000-4000-8000-0000005202b1', '00000000-0000-4000-8000-0000005200b1',
   '00000000-0000-4000-8000-0000005201b1', 'Lentidão · orders-api', 'SIGNAL_LATENCY', 'medium',
   'SIG-LATENCY', '1', '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', 'signal');
insert into soren.incident_signals (id, tenant_id, incident_id, integration_id, signal_kind,
  app_type, service, window_minutes, threshold, unit, observed, peak, first_breach_at,
  last_breach_at, series)
values
  ('00000000-0000-4000-8000-0000005203a1', '00000000-0000-4000-8000-0000005200a1',
   '00000000-0000-4000-8000-0000005202a1', '00000000-0000-4000-8000-0000005201a1', 'latency',
   'cloud_run', 'orders-api', 10, 2000, 'ms', 2100, 2400,
   '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]'),
  ('00000000-0000-4000-8000-0000005203b1', '00000000-0000-4000-8000-0000005200b1',
   '00000000-0000-4000-8000-0000005202b1', '00000000-0000-4000-8000-0000005201b1', 'latency',
   'cloud_run', 'orders-api', 10, 2000, 'ms', 2200, 2500,
   '2026-12-18T14:00:00Z', '2026-12-18T14:10:00Z', '[]');

insert into soren.diagnoses (id, tenant_id, incident_id, version, status, stage, requested_mode,
  mode, processing_key)
values ('00000000-0000-4000-8000-0000005204a1', '00000000-0000-4000-8000-0000005200a1',
  '00000000-0000-4000-8000-0000005202a1', 1, 'running', 'verification', 'hybrid', 'hybrid',
  'k-52a');

select plan(6);

-- The signal evidence of its own tenant is accepted.
insert into soren.diagnosis_evidence (tenant_id, diagnosis_id, rank, kind, signal_id, label, finding)
values ('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-0000005204a1', 1, 'signal',
  '00000000-0000-4000-8000-0000005203a1', 'Sinal', 'p95 de 2,1 s contra o limite de 2 s.');
select is(
  (select signal_id from soren.diagnosis_evidence
   where diagnosis_id = '00000000-0000-4000-8000-0000005204a1'),
  '00000000-0000-4000-8000-0000005203a1'::uuid,
  'the signal evidence is stored with its signal'
);

-- A signal of another tenant is refused by the composite FK.
select throws_ok(
  $$insert into soren.diagnosis_evidence (tenant_id, diagnosis_id, rank, kind, signal_id, label,
    finding)
    values ('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-0000005204a1', 2,
    'signal', '00000000-0000-4000-8000-0000005203b1', 'Sinal', 'Outro tenant.')$$,
  '23503', null, 'a signal of another tenant is refused'
);

-- Two references are refused (the one-ref check now counts signal_id).
select throws_ok(
  $$insert into soren.diagnosis_evidence (tenant_id, diagnosis_id, rank, kind, signal_id,
    event_id, event_timestamp, label, finding)
    values ('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-0000005204a1', 2,
    'signal', '00000000-0000-4000-8000-0000005203a1', '00000000-0000-4000-8000-0000005205a1',
    '2026-12-18T14:00:00Z', 'Sinal', 'Duas referências.')$$,
  '23514', null, 'an evidence row with two references is refused'
);

-- The execution kinds keep working, and an unknown kind stays refused.
select soren.ensure_event_partition('2026-12-18');
insert into soren.events (id, tenant_id, integration_id, timestamp, schema_version, source,
  operation, severity, dedup_key)
values ('00000000-0000-4000-8000-0000005205a1', '00000000-0000-4000-8000-0000005200a1',
  '00000000-0000-4000-8000-0000005201a1', '2026-12-18T14:00:00Z', '1.0',
  '{"provider": "gcp"}', 'run', 'ERROR', 'dedup-52a');
insert into soren.diagnosis_evidence (tenant_id, diagnosis_id, rank, kind, event_id,
  event_timestamp, label, finding)
values ('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-0000005204a1', 3, 'event',
  '00000000-0000-4000-8000-0000005205a1', '2026-12-18T14:00:00Z', 'Evento', '504 no gateway.');
select is(
  (select count(*)::int from soren.diagnosis_evidence
   where diagnosis_id = '00000000-0000-4000-8000-0000005204a1'), 2,
  'the event evidence keeps working next to the signal one'
);
select throws_ok(
  $$insert into soren.diagnosis_evidence (tenant_id, diagnosis_id, rank, kind, signal_id, label,
    finding)
    values ('00000000-0000-4000-8000-0000005200a1', '00000000-0000-4000-8000-0000005204a1', 4,
    'log', '00000000-0000-4000-8000-0000005203a1', 'Log', 'Kind fora da lista.')$$,
  '23514', null, 'a kind outside the list is still refused'
);

-- The evidence goes away with its signal.
delete from soren.incidents where id = '00000000-0000-4000-8000-0000005202a1';
select is(
  (select count(*)::int from soren.diagnosis_evidence
   where diagnosis_id = '00000000-0000-4000-8000-0000005204a1'
     and kind = 'signal'), 0,
  'deleting the incident cascades to the signal evidence'
);

select * from finish();
rollback;
