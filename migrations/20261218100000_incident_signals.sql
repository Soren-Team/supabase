-- Delivery 6 of the "GCP + latency" phase, part 1 (spec 3.1, RF01 to RF03):
-- the incident gains a signal origin, and the signal snapshot gets its own
-- table.
--
-- A signal incident is opened from a number of `soren.service_metrics` that
-- stayed above (or below) a threshold for a sustained window. It has
-- `execution_count = 0` and no rows in `incident_executions`: nothing in the
-- baseline presumes otherwise (checked: the transition trigger, the webhook
-- trigger, `read_incident_detail` (executions and evidence coalesce to []),
-- `request_diagnosis`, the digest joins (LEFT JOIN) and the FK triggers).
--
-- The trigger-based webhook and the data API both publish incident fields:
-- `soren.incident_snapshot` builds the webhook subject, and `soren.read_incident`
-- feeds the `soren_read` list/detail functions. Both are used, so both gain
-- `origin`.

-- RF01: the origin of an incident. Existing rows keep 'executions' by default.
alter table soren.incidents add column origin text not null default 'executions';
alter table soren.incidents
  add constraint incidents_origin_check check (origin = any (array['executions'::text, 'signal'::text]));
comment on column soren.incidents.origin is
  'How the incident was opened: executions (rule over failed executions, the only kind before) or signal (a Monitoring metric over its threshold).';

-- The snapshot travels in the webhook subject.
create or replace function soren.incident_snapshot(incident soren.incidents) returns jsonb
    language sql stable security definer
    set search_path to ''
    as $$
  select jsonb_build_object(
    'id', incident.id, 'number', incident.number, 'title', incident.title,
    'severity', incident.severity, 'status', incident.status, 'category', incident.category,
    'origin', incident.origin,
    'environment', g.environment, 'integration', jsonb_build_object('id', g.id, 'name', g.name))
  from soren.integrations g where g.tenant_id = incident.tenant_id and g.id = incident.integration_id
$$;

-- The list and detail readers of the data API.
create or replace function soren.read_incident(n soren.incidents, i soren.integrations) returns jsonb
    language sql stable
    set search_path to ''
    as $$
  select jsonb_build_object(
    'id', n.id, 'number', n.number, 'title', n.title, 'category', n.category,
    'severity', n.severity, 'status', n.status, 'rule_code', n.rule_code,
    'rule_version', n.rule_version, 'integration_id', n.integration_id,
    'integration_name', i.name, 'environment', i.environment,
    'first_seen_at', n.first_seen_at, 'last_seen_at', n.last_seen_at,
    'execution_count', n.execution_count, 'assignee_id', n.assignee_id,
    'resolved_at', n.resolved_at, 'origin', n.origin
  )
$$;

-- Postgres allows no subquery inside a check constraint, so the series
-- validation lives in an immutable helper: an array of at most 144 points,
-- each point an object.
create function soren.signal_series_ok(series jsonb) returns boolean
    language plpgsql immutable
    as $$
begin
  if jsonb_typeof(signal_series_ok.series) <> 'array'
    or jsonb_array_length(signal_series_ok.series) > 144 then
    return false;
  end if;
  return not exists (
    select 1 from jsonb_array_elements(signal_series_ok.series) e
    where jsonb_typeof(e) <> 'object'
  );
end;
$$;

-- RF02: one row per signal incident: what breached, over which service, and
-- the series snapshot that keeps the incident readable after the aggregates
-- expire (45 days). Series has only numbers and the service name: no personal
-- data.
create table soren.incident_signals (
    id uuid default gen_random_uuid() not null primary key,
    tenant_id uuid not null,
    incident_id uuid not null,
    integration_id uuid not null,
    signal_kind text not null,
    app_type text not null,
    service text not null,
    window_minutes integer not null,
    threshold numeric not null,
    unit text not null,
    observed numeric not null,
    peak numeric not null,
    first_breach_at timestamptz not null,
    last_breach_at timestamptz not null,
    series jsonb not null,
    created_at timestamptz default now() not null,
    updated_at timestamptz default now() not null,
    constraint incident_signals_signal_kind_check check (
      signal_kind = any (array['latency'::text, 'errors'::text, 'timeout'::text, 'stopped'::text,
        'volume'::text, 'backlog'::text])),
    constraint incident_signals_app_type_check check (
      app_type = any (array['cloud_run'::text, 'cloud_functions'::text, 'gke'::text,
        'apigee'::text, 'pubsub'::text, 'other'::text])),
    constraint incident_signals_service_check check (
      char_length(btrim(service)) between 1 and 128),
    constraint incident_signals_window_minutes_check check (
      window_minutes between 1 and 1440),
    constraint incident_signals_unit_check check (
      unit = any (array['ms'::text, 'percent'::text, 'count'::text, 'seconds'::text])),
    constraint incident_signals_breach_check check (last_breach_at >= first_breach_at),
    constraint incident_signals_series_check check (soren.signal_series_ok(series))
);


comment on table soren.incident_signals is
  'Signal snapshot of an incident opened by a metric over its threshold: the breach facts and the series of up to 144 buckets.';

-- Same tenant links as the neighboring tables. One signal per incident.
alter table soren.incident_signals
  add constraint incident_signals_tenant_id_fkey
  foreign key (tenant_id) references soren.tenants(id) on delete cascade;
alter table soren.incident_signals
  add constraint incident_signals_tenant_id_incident_id_fkey
  foreign key (tenant_id, incident_id)
  references soren.incidents(tenant_id, id) on delete cascade;
alter table soren.incident_signals
  add constraint incident_signals_incident_id_key unique (incident_id);
alter table soren.incident_signals
  add constraint incident_signals_tenant_id_integration_id_fkey
  foreign key (tenant_id, integration_id)
  references soren.integrations(tenant_id, id) on delete cascade;
-- Lets `diagnosis_evidence` reference the signal with a same-tenant composite FK.
alter table soren.incident_signals
  add constraint incident_signals_tenant_id_id_key unique (tenant_id, id);

create index incident_signals_query_idx
  on soren.incident_signals (tenant_id, integration_id, signal_kind, service);

-- RF03: members read only their own tenant; nobody else reads or writes. The
-- platform role writes, as it does for incidents.
alter table soren.incident_signals enable row level security;

create policy incident_signals_select on soren.incident_signals
  for select to authenticated
  using (tenant_id = (select soren.current_tenant_id()));

grant select on table soren.incident_signals to authenticated;
grant all on table soren.incident_signals to service_role;

create trigger incident_signals_set_updated_at
  before update on soren.incident_signals
  for each row execute function soren.set_updated_at();

-- The incident rows reference the rule catalog (composite FK), so the six
-- signal rules enter `rule_definitions` with the rule_version the opener uses
-- ('1'). Descriptions are product text in pt-BR, like the existing catalog.
insert into soren.rule_definitions (code, version, category, severity_hint, description, active)
values
  ('SIG-LATENCY', '1', 'SIGNAL_LATENCY', 'medium',
    'Latência p95 acima do limite por tempo sustentado (sinal do Monitoring).', true),
  ('SIG-ERRORS', '1', 'SIGNAL_ERRORS', 'high',
    'Taxa de erros 5xx acima do limite por tempo sustentado (sinal do Monitoring).', true),
  ('SIG-TIMEOUT', '1', 'SIGNAL_TIMEOUT', 'medium',
    'Estouros de tempo (HTTP 504) acima do limite por tempo sustentado (sinal do Monitoring).', true),
  ('SIG-STOPPED', '1', 'SIGNAL_STOPPED', 'high',
    'Serviço sem chamadas na janela configurada (sinal do Monitoring).', true),
  ('SIG-VOLUME', '1', 'SIGNAL_VOLUME', 'medium',
    'Volume de chamadas fora da faixa configurada (sinal do Monitoring).', true),
  ('SIG-BACKLOG', '1', 'SIGNAL_BACKLOG', 'medium',
    'Mensagem do Pub/Sub esperando há mais tempo que o limite (sinal do Monitoring).', true)
on conflict (code, version) do nothing;
