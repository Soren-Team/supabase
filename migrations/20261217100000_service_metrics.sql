-- Delivery 4 of the "GCP + latency" phase: per-service aggregates table.
--
-- `soren.service_metrics` stores one row per service, window and source
-- (spec section 6.1). The Cloud Monitoring connector writes it through an
-- idempotent upsert, so re-reading an overlapping window never duplicates rows.
--
-- Retention (RF12): rows older than 45 days go away (PROPOSED value, pending
-- member confirmation; Cloud Monitoring keeps only 6 weeks of
-- original-resolution data). The table follows the retention pattern the
-- baseline already uses for high-volume time series (`soren.events`,
-- `soren.audit_logs`): monthly range partitions, with expired partitions
-- dropped whole by `soren.drop_expired_partitions()`. That routine is already
-- called by the platform retention worker, so this table needs no new
-- scheduled job and no backend change; the 45-day horizon is fixed here
-- (aggregates are platform telemetry, not tenant-configurable data).
--
-- Writes are platform-only: no INSERT/UPDATE/DELETE policy exists, so `anon`
-- and `authenticated` cannot write, and the platform role (service_role,
-- BYPASSRLS) writes directly. Members read only their own tenant's rows.

create table soren.service_metrics (
    tenant_id uuid not null,
    integration_id uuid not null,
    connector_id uuid not null,
    app_type text not null,
    service text not null,
    bucket_start timestamptz not null,
    bucket_seconds integer not null,
    source text not null,
    request_count bigint,
    error_count bigint,
    timeout_count bigint,
    latency_p50_ms double precision,
    latency_p95_ms double precision,
    undelivered_messages bigint,
    oldest_unacked_seconds double precision,
    collected_at timestamptz default now() not null,
    constraint service_metrics_app_type_check check (
      app_type = any (array['cloud_run'::text, 'cloud_functions'::text, 'gke'::text,
        'apigee'::text, 'pubsub'::text, 'other'::text])),
    constraint service_metrics_service_check check (
      char_length(btrim(service)) between 1 and 128),
    constraint service_metrics_bucket_seconds_check check (
      bucket_seconds = any (array[60, 300, 900, 3600])),
    constraint service_metrics_source_check check (
      source = any (array['logging'::text, 'monitoring'::text])),
    constraint service_metrics_request_count_check check (request_count >= 0),
    constraint service_metrics_error_count_check check (error_count >= 0),
    constraint service_metrics_timeout_count_check check (timeout_count >= 0),
    constraint service_metrics_latency_p50_ms_check check (latency_p50_ms >= 0),
    constraint service_metrics_latency_p95_ms_check check (latency_p95_ms >= 0),
    constraint service_metrics_undelivered_messages_check check (undelivered_messages >= 0),
    constraint service_metrics_oldest_unacked_seconds_check check (oldest_unacked_seconds >= 0)
)
partition by range (bucket_start);

comment on table soren.service_metrics is
  'Per-service aggregates (requests, errors, timeouts, latency) per window and source, fed by the GCP Monitoring connector.';

-- The upsert key of the writer: re-reading an already stored window updates the
-- row instead of duplicating it. It includes the partition key, as Postgres
-- requires for a unique constraint on a partitioned table.
alter table soren.service_metrics
  add constraint service_metrics_key unique
  (connector_id, app_type, service, bucket_start, bucket_seconds, source);

-- Query path: a service's windows for one Integration, newest first.
create index service_metrics_query_idx
  on soren.service_metrics (tenant_id, integration_id, service, bucket_start desc);

-- Same tenant links as the neighboring tables (connectors, connector_syncs).
alter table soren.service_metrics
  add constraint service_metrics_tenant_id_fkey
  foreign key (tenant_id) references soren.tenants(id) on delete cascade;
alter table soren.service_metrics
  add constraint service_metrics_tenant_id_integration_id_fkey
  foreign key (tenant_id, integration_id)
  references soren.integrations(tenant_id, id) on delete cascade;
alter table soren.service_metrics
  add constraint service_metrics_tenant_id_connector_id_fkey
  foreign key (tenant_id, connector_id)
  references soren.connectors(tenant_id, id) on delete cascade;

-- RLS: members read only their own Organization; nobody else reads or writes.
alter table soren.service_metrics enable row level security;

create policy service_metrics_select on soren.service_metrics
  for select to authenticated
  using (tenant_id = (select soren.current_tenant_id()));

grant select on table soren.service_metrics to authenticated;
grant all on table soren.service_metrics to service_role;

-- Monthly partitions, like the baseline does for audit_logs, plus a DEFAULT
-- partition as the backstop for a row that lands before its month exists.
create table soren.service_metrics_default partition of soren.service_metrics default;

create table soren.service_metrics_2026_12
  partition of soren.service_metrics
  for values from ('2026-12-01 00:00:00+00') to ('2027-01-01 00:00:00+00');
create table soren.service_metrics_2027_01
  partition of soren.service_metrics
  for values from ('2027-01-01 00:00:00+00') to ('2027-02-01 00:00:00+00');
create table soren.service_metrics_2027_02
  partition of soren.service_metrics
  for values from ('2027-02-01 00:00:00+00') to ('2027-03-01 00:00:00+00');
create table soren.service_metrics_2027_03
  partition of soren.service_metrics
  for values from ('2027-03-01 00:00:00+00') to ('2027-04-01 00:00:00+00');
create table soren.service_metrics_2027_04
  partition of soren.service_metrics
  for values from ('2027-04-01 00:00:00+00') to ('2027-05-01 00:00:00+00');
create table soren.service_metrics_2027_05
  partition of soren.service_metrics
  for values from ('2027-05-01 00:00:00+00') to ('2027-06-01 00:00:00+00');
create table soren.service_metrics_2027_06
  partition of soren.service_metrics
  for values from ('2027-06-01 00:00:00+00') to ('2027-07-01 00:00:00+00');
create table soren.service_metrics_2027_07
  partition of soren.service_metrics
  for values from ('2027-07-01 00:00:00+00') to ('2027-08-01 00:00:00+00');
create table soren.service_metrics_2027_08
  partition of soren.service_metrics
  for values from ('2027-08-01 00:00:00+00') to ('2027-09-01 00:00:00+00');
create table soren.service_metrics_2027_09
  partition of soren.service_metrics
  for values from ('2027-09-01 00:00:00+00') to ('2027-10-01 00:00:00+00');
create table soren.service_metrics_2027_10
  partition of soren.service_metrics
  for values from ('2027-10-01 00:00:00+00') to ('2027-11-01 00:00:00+00');
create table soren.service_metrics_2027_11
  partition of soren.service_metrics
  for values from ('2027-11-01 00:00:00+00') to ('2027-12-01 00:00:00+00');
create table soren.service_metrics_2027_12
  partition of soren.service_metrics
  for values from ('2027-12-01 00:00:00+00') to ('2028-01-01 00:00:00+00');
create table soren.service_metrics_2028_01
  partition of soren.service_metrics
  for values from ('2028-01-01 00:00:00+00') to ('2028-02-01 00:00:00+00');

-- Partitions are reachable directly, so each one gets RLS too (same as the
-- baseline does in `soren.ensure_event_partition`).
alter table soren.service_metrics_default enable row level security;
revoke all on soren.service_metrics_default from anon, authenticated;

-- Creates the month partition of `day` when it does not exist yet, the same way
-- the baseline ensures the `events` partitions. The platform worker can call it
-- before a batch that lands in a month with no partition yet.
create function soren.ensure_service_metric_partition(day date) returns text
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  first_day date := date_trunc('month', day)::date;
  partition_name text := format('service_metrics_%s', to_char(first_day, 'YYYY_MM'));
begin
  -- A partition that already exists: nothing to do, no lock at all. Only the
  -- creation locks the parent table.
  if to_regclass(format('soren.%I', partition_name)) is not null then
    return partition_name;
  end if;
  begin
    execute format(
      'create table soren.%I partition of soren.service_metrics for values from (%L) to (%L)',
      partition_name, first_day::text || ' 00:00:00+00',
      (first_day + interval '1 month')::date::text || ' 00:00:00+00'
    );
  exception when duplicate_table then
    return partition_name;
  -- The month already has rows in the default partition (the helper ran late):
  -- they stay there, and the creation is tried again later, without stalling
  -- the caller.
  when check_violation then
    return null;
  end;
  execute format('alter table soren.%I enable row level security', partition_name);
  execute format('revoke all on soren.%I from anon, authenticated', partition_name);
  return partition_name;
end;
$$;

revoke all on function soren.ensure_service_metric_partition(date) from public;
grant all on function soren.ensure_service_metric_partition(date) to service_role;

-- Retention: the platform retention worker already calls this routine for
-- `events` and `audit_logs`; this version drops whole monthly partitions of
-- `service_metrics` older than the fixed 45-day horizon as well. Nothing
-- references aggregates, so the partition goes whole, with no row-by-row
-- delete first.
create or replace function soren.drop_expired_partitions() returns text[]
    language plpgsql security definer
    set search_path to ''
    as $$
declare
  dropped text[] := '{}'::text[];
  part record;
  horizon timestamptz;
begin
  for part in
    select c.relname, p.relname as parent,
      (regexp_match(pg_get_expr(c.relpartbound, c.oid), 'TO \(''([^'']+)''\)'))[1]::timestamptz as upper_bound
    from pg_inherits i
    join pg_class c on c.oid = i.inhrelid
    join pg_class p on p.oid = i.inhparent
    where p.relnamespace = 'soren'::regnamespace
      and p.relname in ('events', 'audit_logs', 'service_metrics')
      and pg_get_expr(c.relpartbound, c.oid) <> 'DEFAULT'
  loop
    if part.parent = 'service_metrics' then
      horizon := now() - interval '45 days';
    else
      select now() - make_interval(days => greatest(
        (select b.default_days from soren.retention_bounds(case part.parent when 'events' then 'events' else 'audit' end) b),
        coalesce((select max(r.days) from soren.retention_policies r
                  where r.data_class = case part.parent when 'events' then 'events' else 'audit' end), 0)
      )) into horizon;
    end if;
    if part.upper_bound < horizon then
      -- Diagnosis Evidence points at Events (FK with set null): the rows leave first,
      -- applying the FK; then the empty partition goes whole.
      if part.parent = 'events' then
        execute format('delete from soren.%I', part.relname);
      end if;
      execute format('alter table soren.%I detach partition soren.%I', part.parent, part.relname);
      execute format('drop table soren.%I', part.relname);
      dropped := dropped || part.relname::text;
    end if;
  end loop;
  return dropped;
end;
$$;

revoke all on function soren.drop_expired_partitions() from public;
grant all on function soren.drop_expired_partitions() to service_role;
