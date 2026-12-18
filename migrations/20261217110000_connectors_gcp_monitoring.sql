-- Delivery 5 of the "GCP + latency" phase: allow the new connector provider.
--
-- The Cloud Monitoring connector is a provider of its own, `gcp_monitoring`
-- (spec 7.1, RF16): each connector holds its own credential and checkpoint,
-- and the two GCP connectors read different things. `gcp` stays the Cloud
-- Logging provider. Nothing else in the table changes.

alter table soren.connectors drop constraint connectors_provider_check;
alter table soren.connectors
  add constraint connectors_provider_check check (provider = any (
    array['fake'::text, 'gcp'::text, 'gcp_monitoring'::text, 'salesforce'::text,
      'sap'::text, 'odata'::text]));
