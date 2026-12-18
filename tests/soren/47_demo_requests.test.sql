-- Demo requests: platform data outside tenants, written by the landing API
-- through the security-definer function and read by service_role.
begin;
\ir ../helpers/tenancy.psql
select plan(7);

select ok(to_regclass('soren.demo_requests') is not null, 'demo_requests table exists');
select has_function(
  'soren',
  'create_demo_request',
  array['text', 'text', 'text', 'text', 'text[]', 'text', 'text', 'text', 'text']
);
select ok(not has_table_privilege('anon', 'soren.demo_requests', 'SELECT'), 'anon cannot read demo requests');
select ok(has_table_privilege('service_role', 'soren.demo_requests', 'SELECT'), 'service role can read demo requests');

set local role anon;
select lives_ok(
  $$ select soren.create_demo_request(
       'Ana Souza', 'Ana@Acme.Test', 'Acme', 'Head of Integrations',
       array['sap', 'google-cloud'], '', 'First contact', 'pt-BR', '2026-12-14'
     ) $$,
  'anon can record a demo request through the function'
);
reset role;

select is(
  (select count(*)::int from soren.demo_requests),
  1,
  'the demo request is stored'
);
select is(
  (select email || '|' || consent::text || '|' || consent_version
   from soren.demo_requests limit 1),
  'ana@acme.test|true|2026-12-14',
  'the email is normalized and consent with its version is stored'
);

select * from finish();
rollback;
