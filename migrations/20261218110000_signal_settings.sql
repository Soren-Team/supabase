-- Delivery 6, part 2 (spec 3.1, RF04 and RF05): per-integration signal
-- thresholds.
--
-- `soren.signal_settings` holds the overrides the user configured for one
-- Integration and signal kind. A missing row means the defaults that live in
-- the backend code (spec 4.2); this table only stores what was customized.
-- The fine validation of the numbers (ranges, min < max) is the backend's; the
-- database guarantees the shape (object) and the size (2 KB).
--
-- Writing follows the same rule as editing alert rules: Owner or Admin with
-- MFA verified (`soren.is_manager()`), same as the `alert_rules` policies.

create table soren.signal_settings (
    id uuid default gen_random_uuid() not null primary key,
    tenant_id uuid not null,
    integration_id uuid not null,
    signal_kind text not null,
    enabled boolean not null,
    params jsonb not null,
    updated_by uuid default auth.uid(),
    created_at timestamptz default now() not null,
    updated_at timestamptz default now() not null,
    constraint signal_settings_signal_kind_check check (
      signal_kind = any (array['latency'::text, 'errors'::text, 'timeout'::text, 'stopped'::text,
        'volume'::text, 'backlog'::text])),
    constraint signal_settings_params_check check (
      jsonb_typeof(params) = 'object' and octet_length(params::text) <= 2048)
);

comment on table soren.signal_settings is
  'Per-integration overrides of the signal thresholds; a missing row means the defaults of the rules module.';

-- One setting per Integration and signal kind.
alter table soren.signal_settings
  add constraint signal_settings_integration_id_signal_kind_key
  unique (integration_id, signal_kind);

alter table soren.signal_settings
  add constraint signal_settings_tenant_id_fkey
  foreign key (tenant_id) references soren.tenants(id) on delete cascade;
alter table soren.signal_settings
  add constraint signal_settings_tenant_id_integration_id_fkey
  foreign key (tenant_id, integration_id)
  references soren.integrations(tenant_id, id) on delete cascade;
alter table soren.signal_settings
  add constraint signal_settings_updated_by_fkey
  foreign key (updated_by) references auth.users(id) on delete set null;

create index signal_settings_query_idx
  on soren.signal_settings (tenant_id, integration_id, signal_kind);

-- RLS: the tenant reads; only a manager (Owner/Admin with MFA, as the
-- alert_rules policies) writes; anon reads and writes nothing; the platform
-- role writes.
alter table soren.signal_settings enable row level security;

create policy signal_settings_select on soren.signal_settings
  for select to authenticated
  using (tenant_id = (select soren.current_tenant_id()));
create policy signal_settings_insert on soren.signal_settings
  for insert to authenticated
  with check (
    tenant_id = (select soren.current_tenant_id())
    and (select soren.is_manager()));
create policy signal_settings_update on soren.signal_settings
  for update to authenticated
  using (
    tenant_id = (select soren.current_tenant_id())
    and (select soren.is_manager()))
  with check (
    tenant_id = (select soren.current_tenant_id())
    and (select soren.is_manager()));
create policy signal_settings_delete on soren.signal_settings
  for delete to authenticated
  using (
    tenant_id = (select soren.current_tenant_id())
    and (select soren.is_manager()));

grant select, insert, update, delete on table soren.signal_settings to authenticated;
grant all on table soren.signal_settings to service_role;

create trigger signal_settings_set_updated_at
  before update on soren.signal_settings
  for each row execute function soren.set_updated_at();
