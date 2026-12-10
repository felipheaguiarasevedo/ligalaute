-- Somente funções; preserva inscrições, presenças, certificados e permissões existentes.
begin;
do $guard$
begin
  if to_regprocedure('public.laute_course_admin_issue_certificate(uuid)') is null
     or to_regprocedure('public.laute_verify_course_certificate(uuid)') is null then
    raise exception 'A plataforma multicursos precisa estar instalada.';
  end if;
end $guard$;
create or replace function public.laute_verify_course_certificate(p_id uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select x.snapshot||jsonb_build_object('course_id',x.course_id,'id',x.id,'valid',x.revoked_at is null,'issued_at',x.issued_at)
  from public.laute_course_certificates x where x.id=p_id;
$$;
create or replace function public.laute_course_admin_issue_certificate(p_id uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare r public.laute_course_registrations%rowtype; c public.laute_courses%rowtype; s public.laute_course_sessions%rowtype; cert_id uuid; cid text;
begin
  if not coalesce(public.laute_is_admin(),false) then raise exception 'Acesso restrito.';end if;
  select course_id into cid from public.laute_course_registrations where id=p_id;
  if cid is null then raise exception 'Inscrição não localizada.';end if;
  select * into c from public.laute_courses where id=cid for update;
  select * into r from public.laute_course_registrations where id=p_id for update;
  select id into cert_id from public.laute_course_certificates where registration_id=r.id and revoked_at is null;
  if found then return public.laute_verify_course_certificate(cert_id);end if;
  select * into s from public.laute_course_sessions where id=r.session_id;
  if r.status<>'confirmed' or not r.attended or r.payment_status not in ('paid','waived') or not s.completed or clock_timestamp()<s.ends_at then
    raise exception 'A emissão exige inscrição confirmada, pagamento conferido/isento, presença e turno concluído após seu horário final.';
  end if;
  -- A assinatura única faz parte da arte oficial. Não gravar alterações no cadastro do curso.
  if c.id='primeiros-socorros-2026' then
    c.signer_name:='Enfermeiro Mestre Ulysses Moura';
    c.signer_role:='Diretor Científico';
    c.coordinator_name:=null;
    c.coordinator_role:=null;
    c.instructor:=nullif(btrim(c.instructor),'');
  elsif nullif(btrim(c.signer_name),'') is null or nullif(btrim(c.coordinator_name),'') is null then
    raise exception 'Preencha os responsáveis pelo certificado nas configurações antes de emitir.';
  end if;
  insert into public.laute_course_certificates(registration_id,course_id,snapshot) values(r.id,c.id,
    jsonb_build_object('full_name',r.full_name,'title',c.title,'hours',c.hours,'instructor',c.instructor,'session_label',s.label,
      'date',to_char(s.starts_at at time zone 'America/Sao_Paulo','DD/MM/YYYY'),
      'time',to_char(s.starts_at at time zone 'America/Sao_Paulo','HH24:MI'),
      'signer_name',c.signer_name,'signer_role',coalesce(c.signer_role,''),'coordinator_name',c.coordinator_name,'coordinator_role',coalesce(c.coordinator_role,''))) returning id into cert_id;
  insert into public.laute_course_audit(actor,action,course_id,target_id) values(auth.uid(),'certificate_issued',c.id,r.id);
  return public.laute_verify_course_certificate(cert_id);
end $$;
commit;
