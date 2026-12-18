-- Public demo requests from the Soren landing (#131).
-- Platform data, outside tenants: the landing API writes through
-- soren.create_demo_request() as anon and only service_role reads the table.

create table soren.demo_requests (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 1 and 200),
  email text not null check (
    length(email) <= 254
    and email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'
  ),
  company text not null check (length(btrim(company)) between 1 and 200),
  role text not null check (length(btrim(role)) between 1 and 200),
  systems text[] not null check (
    cardinality(systems) between 1 and 4
    and systems <@ array['sap', 'salesforce', 'google-cloud', 'other']::text[]
  ),
  phone text check (phone is null or length(phone) <= 50),
  message text check (message is null or length(message) <= 2000),
  locale text not null default 'pt-BR' check (locale in ('pt-BR', 'en')),
  consent boolean not null default false check (consent),
  consent_version text not null check (length(btrim(consent_version)) between 1 and 50),
  consent_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  status text not null default 'new'
    check (status in ('new', 'crm_synced', 'contacted', 'archived'))
);

create index demo_requests_created_at_idx on soren.demo_requests (created_at desc);

alter table soren.demo_requests enable row level security;

revoke all on table soren.demo_requests from public, anon, authenticated;
grant select, insert, update, delete on table soren.demo_requests to service_role;

comment on table soren.demo_requests is
  'Demo requests submitted on the landing; platform data outside tenants.';

create or replace function soren.create_demo_request(
  p_name text,
  p_email text,
  p_company text,
  p_role text,
  p_systems text[],
  p_phone text,
  p_message text,
  p_locale text,
  p_consent_version text
) returns uuid
language sql
security definer
set search_path = ''
as $$
  insert into soren.demo_requests (
    name, email, company, role, systems, phone, message, locale, consent, consent_version, consent_at
  )
  values (
    btrim(p_name),
    lower(btrim(p_email)),
    btrim(p_company),
    btrim(p_role),
    p_systems,
    nullif(btrim(p_phone), ''),
    nullif(btrim(p_message), ''),
    p_locale,
    true,
    p_consent_version,
    now()
  )
  returning id;
$$;

revoke all on function soren.create_demo_request(
  text, text, text, text, text[], text, text, text, text
) from public;
grant execute on function soren.create_demo_request(
  text, text, text, text, text[], text, text, text, text
) to anon;

comment on function soren.create_demo_request is
  'Records a landing demo request with consent and time; returns the new id.';
