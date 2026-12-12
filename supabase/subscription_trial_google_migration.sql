begin;

alter table public.perfis
  add column if not exists liberacao_manual boolean not null default false;

alter table public.perfis
  add column if not exists trial_inicio_em timestamptz;

alter table public.perfis
  add column if not exists trial_fim_em timestamptz;

alter table public.perfis
  add column if not exists google_assinatura_status text;

alter table public.perfis
  add column if not exists google_assinatura_expira_em timestamptz;

update public.perfis
set trial_inicio_em = criado_em,
    trial_fim_em = criado_em + interval '30 days'
where trial_inicio_em is null or trial_fim_em is null;

update public.perfis
set liberacao_manual = true
where status_acesso = 'ativo' and not liberacao_manual;

alter table public.perfis
  alter column trial_inicio_em set default now(),
  alter column trial_inicio_em set not null,
  alter column trial_fim_em
    set default (now() + interval '30 days'),
  alter column trial_fim_em set not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'perfis_google_assinatura_status_check'
      and conrelid = 'public.perfis'::regclass
  ) then
    alter table public.perfis
      add constraint perfis_google_assinatura_status_check
      check (
        google_assinatura_status is null
        or google_assinatura_status in (
          'active', 'expired', 'canceled', 'pending'
        )
      );
  end if;
end;
$$;

create or replace function public.criar_perfil_e_config()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_tipo text := coalesce(new.raw_user_meta_data ->> 'tipo', 'profissional');
  v_trial_inicio_em timestamptz := now();
begin
  if v_tipo not in ('cliente', 'profissional') then
    raise exception 'Tipo de perfil inválido';
  end if;

  insert into public.perfis (
    id, nome, email, telefone, tipo, trial_inicio_em, trial_fim_em
  )
  values (
    new.id,
    coalesce(nullif(trim(new.raw_user_meta_data ->> 'nome'), ''), split_part(new.email, '@', 1)),
    new.email,
    coalesce(nullif(trim(new.phone), ''), nullif(trim(new.raw_user_meta_data ->> 'telefone'), '')),
    v_tipo,
    v_trial_inicio_em,
    v_trial_inicio_em + interval '30 days'
  );

  if v_tipo = 'profissional' then
    insert into public.profissionais_config (profissional_id) values (new.id);
    insert into public.profissionais_pagamentos (profissional_id) values (new.id);
    insert into public.profissionais_equipe (profissional_id, nome)
    select p.id, p.nome
    from public.perfis p
    where p.id = new.id
      and not exists (
        select 1
        from public.profissionais_equipe e
        where e.profissional_id = p.id
      );
  end if;
  return new;
end;
$$;

create or replace function public.proteger_status_assinatura()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if auth.role() = 'authenticated'
    and coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin'
    and (
      new.status_acesso is distinct from old.status_acesso
      or new.plano_assinatura is distinct from old.plano_assinatura
      or new.liberacao_manual is distinct from old.liberacao_manual
    )
  then
    raise exception 'O status e o plano da assinatura não podem ser alterados pelo usuário';
  end if;

  if auth.role() = 'authenticated'
    and (
      new.trial_inicio_em is distinct from old.trial_inicio_em
      or new.trial_fim_em is distinct from old.trial_fim_em
      or new.google_assinatura_status is distinct from old.google_assinatura_status
      or new.google_assinatura_expira_em is distinct from old.google_assinatura_expira_em
    )
  then
    raise exception 'O período de teste e os dados da assinatura Google não podem ser alterados pelo usuário';
  end if;
  return new;
end;
$$;

drop trigger if exists before_perfil_subscription_update on public.perfis;
create trigger before_perfil_subscription_update
  before update of
    status_acesso,
    plano_assinatura,
    liberacao_manual,
    trial_inicio_em,
    trial_fim_em,
    google_assinatura_status,
    google_assinatura_expira_em
  on public.perfis
  for each row execute function public.proteger_status_assinatura();

create or replace function public.admin_set_access_status(
  p_profile_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(auth.jwt() -> 'app_metadata' ->> 'role', '') <> 'admin' then
    raise exception 'Apenas administradores podem alterar status de acesso';
  end if;

  if p_status is null
    or p_status not in (
      'pendente', 'ativo', 'bloqueado', 'cortesia', 'recusado'
    )
  then
    raise exception 'Status de acesso inválido';
  end if;

  update public.perfis
  set status_acesso = p_status,
      liberacao_manual = p_status = 'ativo'
  where id = p_profile_id and tipo = 'profissional';

  if not found then
    raise exception 'Perfil não encontrado';
  end if;
end;
$$;

revoke all on function public.admin_set_access_status(uuid, text) from public;
grant execute on function public.admin_set_access_status(uuid, text)
  to authenticated;

commit;
