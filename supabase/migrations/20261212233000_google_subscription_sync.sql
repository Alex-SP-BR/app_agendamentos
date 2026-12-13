begin;

create table if not exists public.google_assinaturas (
  profile_id uuid not null references public.perfis(id) on delete cascade,
  purchase_token text not null,
  subscription_id text not null,
  package_name text not null,
  updated_at timestamptz not null default now(),
  primary key (purchase_token)
);

create index if not exists google_assinaturas_profile_id_idx
  on public.google_assinaturas(profile_id);

alter table public.google_assinaturas enable row level security;

revoke all on table public.google_assinaturas from anon, authenticated;

commit;
