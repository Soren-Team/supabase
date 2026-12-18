-- Delivery 7 (spec 6, RF16): the diagnosis evidence accepts the signal kind.
--
-- A diagnosis of a signal incident cites its `soren.incident_signals` row as
-- evidence, so the explanation can point at the measured breach (and, in the
-- hybrid mode, at the series). The `signal_id` column enters the one-reference
-- check: an evidence row still points at at most one source.
--
-- Depends on the `incident_signals` table (H1, PR #197): the FK is composite
-- on (tenant_id, signal_id), so evidence can never cite another tenant's
-- signal.

alter table soren.diagnosis_evidence add column signal_id uuid;

alter table soren.diagnosis_evidence drop constraint diagnosis_evidence_kind_check;
alter table soren.diagnosis_evidence
  add constraint diagnosis_evidence_kind_check check (kind = any (
    array['event'::text, 'raw_log'::text, 'chunk'::text, 'global_chunk'::text,
      'rule_match'::text, 'enrichment'::text, 'signal'::text]));

alter table soren.diagnosis_evidence drop constraint diagnosis_evidence_one_ref;
alter table soren.diagnosis_evidence
  add constraint diagnosis_evidence_one_ref check (
    num_nonnulls(event_id, raw_log_object_id, chunk_id, global_chunk_id, rule_match_id,
      enrichment_id, signal_id) <= 1);

alter table soren.diagnosis_evidence
  add constraint diagnosis_evidence_tenant_id_signal_id_fkey
  foreign key (tenant_id, signal_id)
  references soren.incident_signals(tenant_id, id) on delete cascade;

comment on column soren.diagnosis_evidence.signal_id is
  'The signal snapshot this evidence cites, when kind is signal; same tenant by the composite FK.';
