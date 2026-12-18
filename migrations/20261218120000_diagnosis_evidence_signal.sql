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

-- The insert guard of the diagnosis children requires exactly one reference,
-- and did not know signal_id: a signal-only evidence row would be rejected as
-- reference-less. This version counts it on insert and keeps the reference
-- columns frozen after the diagnosis is final.
create or replace function soren.guard_diagnosis_child() returns trigger
    language plpgsql
    set search_path to ''
    as $$
declare
  parent_status text;
  refs text[] := array['event_id', 'event_timestamp', 'raw_log_object_id', 'chunk_id',
    'global_chunk_id', 'rule_match_id', 'enrichment_id', 'signal_id', 'updated_at'];
begin
  select d.status into parent_status from soren.diagnoses d
  where d.tenant_id = new.tenant_id and d.id = new.diagnosis_id;
  if tg_op = 'INSERT' then
    if parent_status is distinct from 'running' then
      raise exception 'Diagnóstico % não está em andamento', new.diagnosis_id using errcode = 'DR020';
    end if;
    -- Field by field only on Evidence: the other children lack the reference columns.
    if tg_table_name = 'diagnosis_evidence' then
      if num_nonnulls(new.event_id, new.raw_log_object_id, new.chunk_id, new.global_chunk_id,
          new.rule_match_id, new.enrichment_id, new.signal_id) <> 1 then
        raise exception 'Evidência sem referência' using errcode = '23514';
      end if;
    end if;
    return new;
  end if;
  if soren.diagnosis_is_final(parent_status) then
    if tg_table_name = 'diagnosis_evidence' then
      if (to_jsonb(new) - refs) = (to_jsonb(old) - refs)
          and (new.event_id is null or new.event_id = old.event_id)
          and (new.raw_log_object_id is null or new.raw_log_object_id = old.raw_log_object_id)
          and (new.chunk_id is null or new.chunk_id = old.chunk_id)
          and (new.global_chunk_id is null or new.global_chunk_id = old.global_chunk_id)
          and (new.rule_match_id is null or new.rule_match_id = old.rule_match_id)
          and (new.enrichment_id is null or new.enrichment_id = old.enrichment_id)
          and (new.signal_id is null or new.signal_id = old.signal_id) then
        return new;
      end if;
    end if;
    raise exception 'Diagnóstico % já publicado: crie uma nova versão', new.diagnosis_id
      using errcode = 'DR020';
  end if;
  return new;
end;
$$;
