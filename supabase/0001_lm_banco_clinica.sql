-- =====================================================================
-- LM | Gestão Clínica Inteligente — banco da clínica (Supabase / PostgreSQL)
-- Migração 0001 — execute UMA vez no SQL Editor do seu projeto Supabase.
--
-- Modelo de segurança
--  * Nenhuma tabela é exposta diretamente pela API (sem GRANT para anon/authenticated,
--    RLS ligado e sem políticas = acesso direto negado).
--  * Todo acesso passa por funções (RPC) que conferem, no servidor:
--      - se o usuário está autenticado (auth.uid());
--      - se é membro ATIVO da clínica;
--      - se o perfil dele pode ler/gravar aquela área (tabela lm_perms).
--  * Cada registro tem número de versão. Uma gravação só é aceita se o
--    aparelho informar a versão que leu; caso contrário o servidor recusa
--    (conflito) e nada é sobrescrito em silêncio.
--  * Toda criação/alteração/exclusão gera uma linha em lm_audit (gatilho no
--    servidor, com usuário, perfil, data/hora e a versão anterior do registro).
--  * Exclusões feitas pelo aplicativo são lógicas (deleted = true) e
--    recuperáveis pela auditoria.
-- =====================================================================

-- ---------- tabelas ----------
create table if not exists public.lm_clinics (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (length(name) between 1 and 200),
  meta        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now(),
  created_by  uuid
);

create table if not exists public.lm_members (
  clinic_id    uuid not null references public.lm_clinics(id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  role         text not null check (role in ('admin','profissional','recepcao','financeiro')),
  display_name text not null default '',
  email        text not null default '',
  active       boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  primary key (clinic_id, user_id)
);
create index if not exists lm_members_user_idx on public.lm_members(user_id);

-- Permissões por perfil e área de dados (editável pelo administrador do banco).
create table if not exists public.lm_perms (
  role       text not null check (role in ('admin','profissional','recepcao','financeiro')),
  area       text not null,
  can_read   boolean not null default false,
  can_write  boolean not null default false,
  primary key (role, area)
);

create sequence if not exists public.lm_seq;

create table if not exists public.lm_records (
  clinic_id   uuid not null references public.lm_clinics(id) on delete cascade,
  coll        text not null check (coll ~ '^[A-Za-z][A-Za-z0-9_]{0,40}$'),
  id          text not null check (length(id) between 1 and 300),
  data        jsonb,
  deleted     boolean not null default false,
  version     integer not null check (version >= 1),
  seq         bigint not null default nextval('public.lm_seq'),
  device      text not null default '',
  created_at  timestamptz not null default now(),
  created_by  uuid,
  updated_at  timestamptz not null default now(),
  updated_by  uuid,
  primary key (clinic_id, coll, id)
);
create index if not exists lm_records_seq_idx on public.lm_records(clinic_id, seq);

create table if not exists public.lm_audit (
  id           bigserial primary key,
  at           timestamptz not null default now(),
  clinic_id    uuid not null,
  user_id      uuid,
  email        text,
  role         text,
  op           text not null,
  coll         text not null,
  rec_id       text not null,
  version_old  integer,
  version_new  integer,
  device       text,
  data_old     jsonb
);
create index if not exists lm_audit_clinic_idx on public.lm_audit(clinic_id, id desc);

-- Acesso direto às tabelas: bloqueado (somente pelas funções abaixo).
alter table public.lm_clinics enable row level security;
alter table public.lm_members enable row level security;
alter table public.lm_perms   enable row level security;
alter table public.lm_records enable row level security;
alter table public.lm_audit   enable row level security;
revoke all on public.lm_clinics, public.lm_members, public.lm_perms, public.lm_records, public.lm_audit from anon, authenticated;
revoke all on sequence public.lm_seq, public.lm_audit_id_seq from anon, authenticated;

-- ---------- permissões padrão por perfil ----------
-- Áreas = coleções do aplicativo. "app" = auditoria interna do app;
-- "app.settings" = configurações da clínica; "files" = fotos e arquivos.
insert into public.lm_perms(role, area, can_read, can_write)
select r.role, a.area,
       case
         when r.role in ('admin','profissional') then true
         when r.role = 'recepcao'   then a.area in ('patients','procedures','appointments','blocks','waitlist','budgets','templates','docs','activity','app','app.settings')
         when r.role = 'financeiro' then a.area in ('patients','procedures','appointments','budgets','templates','products','lots','moves','transactions','activity','app','app.settings')
       end,
       case
         when r.role = 'admin' then true
         when r.role = 'profissional' then a.area <> 'app.settings'
         when r.role = 'recepcao'   then a.area in ('patients','appointments','blocks','waitlist','budgets','docs','activity','app')
         when r.role = 'financeiro' then a.area in ('procedures','budgets','products','lots','moves','transactions','activity','app')
       end
from (values ('admin'),('profissional'),('recepcao'),('financeiro')) r(role)
cross join (values
  ('patients'),('anamneses'),('procedures'),('appointments'),('blocks'),('waitlist'),
  ('attendances'),('notes'),('plans'),('budgets'),('templates'),('docs'),('products'),
  ('lots'),('moves'),('transactions'),('followups'),('faceCycles'),('allergies'),
  ('substances'),('safetyRules'),('safetyLog'),('skincare'),('safetyProfiles'),
  ('activity'),('app'),('app.settings'),('files')
) a(area)
on conflict (role, area) do nothing;

-- ---------- funções auxiliares (não expostas) ----------
create or replace function public.lm_area(p_coll text, p_id text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_coll = 'app' and p_id = 'settings' then 'app.settings'
    when p_coll = 'app' and p_id like 'order.%' then substr(p_id, 7)
    when p_coll = 'app' then 'app'
    else p_coll end
$$;

create or replace function public.lm_role(p_clinic uuid)
returns text language sql stable security definer set search_path = '' as $$
  select m.role from public.lm_members m
  where m.clinic_id = p_clinic and m.user_id = auth.uid() and m.active
$$;

create or replace function public.lm_can(p_clinic uuid, p_area text, p_write boolean)
returns boolean language sql stable security definer set search_path = '' as $$
  select coalesce((
    select case when p_write then p.can_write else p.can_read end
    from public.lm_perms p
    where p.role = public.lm_role(p_clinic) and p.area = p_area
  ), false)
$$;

create or replace function public.lm_require_member(p_clinic uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare r text;
begin
  if auth.uid() is null then
    raise exception 'Sessão inválida ou expirada. Entre novamente.' using errcode = '28000';
  end if;
  r := public.lm_role(p_clinic);
  if r is null then
    raise exception 'Seu usuário não está ativo nesta clínica.' using errcode = '42501';
  end if;
  return r;
end $$;

create or replace function public.lm_require_admin(p_clinic uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
begin
  if public.lm_require_member(p_clinic) <> 'admin' then
    raise exception 'Somente o administrador da clínica pode fazer isso.' using errcode = '42501';
  end if;
end $$;

-- ---------- auditoria no servidor ----------
create or replace function public.lm_audit_trg()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  o public.lm_records;
  n public.lm_records;
  v_op text;
  v_email text;
  v_role text;
  v_keep boolean;
begin
  if tg_op = 'INSERT' then n := new; v_op := 'criar';
  elsif tg_op = 'UPDATE' then
    o := old; n := new;
    v_op := case when n.deleted and not o.deleted then 'excluir'
                 when o.deleted and not n.deleted then 'restaurar'
                 else 'alterar' end;
  else o := old; v_op := 'apagar_definitivo';
  end if;
  select u.email into v_email from auth.users u where u.id = auth.uid();
  select m.role into v_role from public.lm_members m
   where m.clinic_id = coalesce(n.clinic_id, o.clinic_id) and m.user_id = auth.uid();
  v_keep := not (coalesce(n.coll, o.coll) = 'activity' or (coalesce(n.coll, o.coll) = 'app' and coalesce(n.id, o.id) = 'audit'));
  insert into public.lm_audit(clinic_id, user_id, email, role, op, coll, rec_id, version_old, version_new, device, data_old)
  values (coalesce(n.clinic_id, o.clinic_id), auth.uid(), v_email, v_role, v_op,
          coalesce(n.coll, o.coll), coalesce(n.id, o.id), o.version, n.version,
          coalesce(n.device, o.device), case when v_keep then o.data else null end);
  return null;
end $$;

drop trigger if exists lm_records_audit on public.lm_records;
create trigger lm_records_audit after insert or update or delete on public.lm_records
for each row execute function public.lm_audit_trg();

-- Proteção extra: versão só avança de 1 em 1 e chaves não mudam.
create or replace function public.lm_version_trg()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.clinic_id <> old.clinic_id or new.coll <> old.coll or new.id <> old.id then
    raise exception 'Chave do registro não pode ser alterada' using errcode = '22023';
  end if;
  if new.version <> old.version + 1 then
    raise exception 'version_conflict' using errcode = 'LM409';
  end if;
  new.created_at := old.created_at;
  new.created_by := old.created_by;
  return new;
end $$;

drop trigger if exists lm_records_version on public.lm_records;
create trigger lm_records_version before update on public.lm_records
for each row execute function public.lm_version_trg();

-- ---------- funções da API (RPC) ----------

-- Quem sou eu, a que clínica pertenço, com qual perfil e permissões.
create or replace function public.lm_whoami()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sessão inválida ou expirada. Entre novamente.' using errcode = '28000';
  end if;
  select jsonb_build_object(
    'user_id', auth.uid(),
    'email', (select u.email from auth.users u where u.id = auth.uid()),
    'clinic_exists', exists(select 1 from public.lm_clinics),
    'memberships', coalesce((
      select jsonb_agg(jsonb_build_object(
        'clinic_id', m.clinic_id, 'clinic_name', c.name, 'role', m.role,
        'display_name', m.display_name, 'active', m.active,
        'perms', (select jsonb_object_agg(p.area, jsonb_build_array(p.can_read, p.can_write))
                  from public.lm_perms p where p.role = m.role)
      ) order by m.created_at)
      from public.lm_members m join public.lm_clinics c on c.id = m.clinic_id
      where m.user_id = auth.uid()), '[]'::jsonb)
  ) into v;
  return v;
end $$;

-- Primeira instalação: cria a clínica e torna quem criou administrador.
-- Só funciona enquanto não existir nenhuma clínica neste banco.
create or replace function public.lm_create_clinic(p_name text, p_display_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_email text;
begin
  if auth.uid() is null then
    raise exception 'Sessão inválida ou expirada. Entre novamente.' using errcode = '28000';
  end if;
  perform pg_advisory_xact_lock(424242);
  if exists(select 1 from public.lm_clinics) then
    raise exception 'Já existe uma clínica configurada neste banco. Peça ao administrador para incluir você na equipe.' using errcode = '42501';
  end if;
  if coalesce(trim(p_name), '') = '' then
    raise exception 'Informe o nome da clínica.' using errcode = '22023';
  end if;
  select u.email into v_email from auth.users u where u.id = auth.uid();
  insert into public.lm_clinics(name, created_by) values (trim(p_name), auth.uid()) returning id into v_id;
  insert into public.lm_members(clinic_id, user_id, role, display_name, email)
  values (v_id, auth.uid(), 'admin', coalesce(nullif(trim(p_display_name), ''), v_email, ''), coalesce(v_email, ''));
  return v_id;
end $$;

create or replace function public.lm_get_meta(p_clinic uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_member(p_clinic);
  select c.meta into v from public.lm_clinics c where c.id = p_clinic;
  return coalesce(v, '{}'::jsonb);
end $$;

create or replace function public.lm_set_meta(p_clinic uuid, p_meta jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  perform public.lm_require_admin(p_clinic);
  if p_meta is null or jsonb_typeof(p_meta) <> 'object' then
    raise exception 'Metadados inválidos' using errcode = '22023';
  end if;
  update public.lm_clinics set meta = p_meta where id = p_clinic;
  return p_meta;
end $$;

-- Lista completa de versões visíveis ao usuário (sem os dados).
create or replace function public.lm_versions(p_clinic uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_rows jsonb; v_cur bigint;
begin
  perform public.lm_require_member(p_clinic);
  select coalesce(max(r.seq), 0) into v_cur from public.lm_records r where r.clinic_id = p_clinic;
  select coalesce(jsonb_agg(jsonb_build_array(r.coll, r.id, r.version, r.deleted)), '[]'::jsonb)
    into v_rows
    from public.lm_records r
   where r.clinic_id = p_clinic
     and public.lm_can(p_clinic, public.lm_area(r.coll, r.id), false);
  return jsonb_build_object('cursor', v_cur, 'rows', v_rows, 'full', true);
end $$;

-- Mudanças desde um cursor (consulta leve, feita a cada poucos segundos).
create or replace function public.lm_changes(p_clinic uuid, p_since bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_rows jsonb; v_cur bigint; v_n int;
begin
  perform public.lm_require_member(p_clinic);
  with ch as (
    select r.coll, r.id, r.version, r.deleted, r.seq
      from public.lm_records r
     where r.clinic_id = p_clinic and r.seq > coalesce(p_since, 0)
     order by r.seq
     limit 2000
  )
  select coalesce(jsonb_agg(jsonb_build_array(ch.coll, ch.id, ch.version, ch.deleted))
                  filter (where public.lm_can(p_clinic, public.lm_area(ch.coll, ch.id), false)), '[]'::jsonb),
         max(ch.seq), count(*)
    into v_rows, v_cur, v_n
    from ch;
  if v_n < 2000 then
    select greatest(coalesce(max(r.seq), 0), coalesce(p_since, 0)) into v_cur
      from public.lm_records r where r.clinic_id = p_clinic;
  end if;
  return jsonb_build_object('cursor', coalesce(v_cur, p_since, 0), 'rows', v_rows, 'more', v_n >= 2000);
end $$;

-- Busca o conteúdo de registros específicos (até 500 por chamada).
create or replace function public.lm_pull(p_clinic uuid, p_keys jsonb)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_member(p_clinic);
  if jsonb_typeof(p_keys) <> 'array' or jsonb_array_length(p_keys) > 500 then
    raise exception 'Lista de registros inválida (máximo 500 por consulta)' using errcode = '22023';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'c', r.coll, 'id', r.id, 'v', r.version, 'del', r.deleted, 'd', r.data,
           'at', r.updated_at, 'by', r.updated_by, 'dev', r.device)), '[]'::jsonb)
    into v
    from jsonb_array_elements(p_keys) k
    join public.lm_records r
      on r.clinic_id = p_clinic and r.coll = k->>0 and r.id = k->>1
   where public.lm_can(p_clinic, public.lm_area(r.coll, r.id), false);
  return v;
end $$;

-- Todos os registros de uma coleção (usado na migração inicial).
create or replace function public.lm_pull_coll(p_clinic uuid, p_coll text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_member(p_clinic);
  select coalesce(jsonb_agg(jsonb_build_object(
           'c', r.coll, 'id', r.id, 'v', r.version, 'del', r.deleted, 'd', r.data,
           'at', r.updated_at, 'by', r.updated_by, 'dev', r.device)), '[]'::jsonb)
    into v
    from public.lm_records r
   where r.clinic_id = p_clinic and r.coll = p_coll
     and public.lm_can(p_clinic, public.lm_area(r.coll, r.id), false);
  return v;
end $$;

-- Grava um registro. p_expected = versão lida pelo aparelho (0 = registro novo).
-- Se a versão no servidor for outra, recusa com o código LM409 (conflito).
create or replace function public.lm_put(p_clinic uuid, p_coll text, p_id text, p_data jsonb, p_expected integer, p_device text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ver integer; v_at timestamptz;
begin
  perform public.lm_require_member(p_clinic);
  if not public.lm_can(p_clinic, public.lm_area(p_coll, p_id), true) then
    raise exception 'Seu perfil não tem permissão para alterar esta área (%).', public.lm_area(p_coll, p_id) using errcode = '42501';
  end if;
  if p_data is null or jsonb_typeof(p_data) = 'null' then
    raise exception 'Registro vazio' using errcode = '22023';
  end if;
  if octet_length(p_data::text) > 5000000 then
    raise exception 'Registro grande demais (limite de 5 MB por registro)' using errcode = '22023';
  end if;
  if coalesce(p_expected, 0) = 0 then
    insert into public.lm_records(clinic_id, coll, id, data, version, device, created_by, updated_by)
    values (p_clinic, p_coll, p_id, p_data, 1, left(coalesce(p_device, ''), 80), auth.uid(), auth.uid())
    on conflict (clinic_id, coll, id) do nothing
    returning version, updated_at into v_ver, v_at;
  else
    update public.lm_records r
       set data = p_data, deleted = false, version = r.version + 1,
           seq = nextval('public.lm_seq'), device = left(coalesce(p_device, ''), 80),
           updated_at = now(), updated_by = auth.uid()
     where r.clinic_id = p_clinic and r.coll = p_coll and r.id = p_id and r.version = p_expected
    returning r.version, r.updated_at into v_ver, v_at;
  end if;
  if v_ver is null then
    raise exception 'version_conflict' using errcode = 'LM409';
  end if;
  return jsonb_build_object('v', v_ver, 'at', v_at);
end $$;

-- Gravação em lote (até 200 registros) — usada no envio inicial da base.
-- Tudo ou nada: se um item estiver em conflito ou sem permissão, nenhum é gravado.
create or replace function public.lm_put_many(p_clinic uuid, p_items jsonb, p_device text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare it jsonb; v_out jsonb := '[]'::jsonb; r jsonb;
begin
  perform public.lm_require_member(p_clinic);
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) > 200 then
    raise exception 'Lote inválido (máximo 200 registros)' using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_items) loop
    r := public.lm_put(p_clinic, it->>'c', it->>'id', it->'d', coalesce((it->>'e')::integer, 0), p_device);
    v_out := v_out || to_jsonb((r->>'v')::integer);
  end loop;
  return v_out;
end $$;

-- Exclusão lógica (recuperável pela auditoria).
create or replace function public.lm_del(p_clinic uuid, p_coll text, p_id text, p_expected integer, p_device text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_ver integer; v_cur public.lm_records;
begin
  perform public.lm_require_member(p_clinic);
  if not public.lm_can(p_clinic, public.lm_area(p_coll, p_id), true) then
    raise exception 'Seu perfil não tem permissão para excluir nesta área (%).', public.lm_area(p_coll, p_id) using errcode = '42501';
  end if;
  select * into v_cur from public.lm_records r where r.clinic_id = p_clinic and r.coll = p_coll and r.id = p_id;
  if not found or v_cur.deleted then
    return jsonb_build_object('v', coalesce(v_cur.version, 0), 'noop', true);
  end if;
  update public.lm_records r
     set data = null, deleted = true, version = r.version + 1,
         seq = nextval('public.lm_seq'), device = left(coalesce(p_device, ''), 80),
         updated_at = now(), updated_by = auth.uid()
   where r.clinic_id = p_clinic and r.coll = p_coll and r.id = p_id and r.version = p_expected
  returning r.version into v_ver;
  if v_ver is null then
    raise exception 'version_conflict' using errcode = 'LM409';
  end if;
  return jsonb_build_object('v', v_ver);
end $$;

-- ---------- equipe ----------
create or replace function public.lm_team(p_clinic uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_role text; v jsonb;
begin
  v_role := public.lm_require_member(p_clinic);
  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', m.user_id, 'display_name', m.display_name, 'role', m.role, 'active', m.active,
           'email', case when v_role = 'admin' or m.user_id = auth.uid() then m.email else null end,
           'last_sign_in_at', case when v_role = 'admin' then u.last_sign_in_at else null end,
           'created_at', m.created_at) order by m.active desc, m.display_name), '[]'::jsonb)
    into v
    from public.lm_members m left join auth.users u on u.id = m.user_id
   where m.clinic_id = p_clinic;
  return v;
end $$;

-- Inclui ou altera um colaborador. O usuário precisa existir em
-- Authentication → Users (convite por e-mail feito no painel do Supabase).
create or replace function public.lm_member_upsert(p_clinic uuid, p_email text, p_role text, p_display_name text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_uid uuid; v_email text; v_old text;
begin
  perform public.lm_require_admin(p_clinic);
  if p_role not in ('admin','profissional','recepcao','financeiro') then
    raise exception 'Perfil inválido' using errcode = '22023';
  end if;
  select u.id, u.email into v_uid, v_email from auth.users u where lower(u.email) = lower(trim(p_email)) limit 1;
  if v_uid is null then
    raise exception 'Nenhum usuário com este e-mail. Convide-o primeiro no Supabase (Authentication → Users → Invite user).' using errcode = 'P0002';
  end if;
  select m.role into v_old from public.lm_members m where m.clinic_id = p_clinic and m.user_id = v_uid;
  if v_old = 'admin' and p_role <> 'admin'
     and (select count(*) from public.lm_members m where m.clinic_id = p_clinic and m.role = 'admin' and m.active) <= 1 then
    raise exception 'A clínica precisa de pelo menos um administrador ativo.' using errcode = '42501';
  end if;
  insert into public.lm_members(clinic_id, user_id, role, display_name, email)
  values (p_clinic, v_uid, p_role, coalesce(nullif(trim(p_display_name), ''), v_email), v_email)
  on conflict (clinic_id, user_id) do update
    set role = excluded.role,
        display_name = coalesce(nullif(trim(p_display_name), ''), public.lm_members.display_name),
        active = true, updated_at = now();
  insert into public.lm_audit(clinic_id, user_id, email, role, op, coll, rec_id, device)
  values (p_clinic, auth.uid(), (select u.email from auth.users u where u.id = auth.uid()), 'admin',
          case when v_old is null then 'equipe_incluir' else 'equipe_alterar' end, 'equipe', v_email, p_role);
  return jsonb_build_object('user_id', v_uid, 'email', v_email, 'role', p_role);
end $$;

create or replace function public.lm_member_set_active(p_clinic uuid, p_user uuid, p_active boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_role text; v_email text;
begin
  perform public.lm_require_admin(p_clinic);
  select m.role, m.email into v_role, v_email from public.lm_members m where m.clinic_id = p_clinic and m.user_id = p_user;
  if v_role is null then
    raise exception 'Colaborador não encontrado' using errcode = 'P0002';
  end if;
  if not p_active and p_user = auth.uid() then
    raise exception 'Você não pode desativar o próprio acesso.' using errcode = '42501';
  end if;
  if not p_active and v_role = 'admin'
     and (select count(*) from public.lm_members m where m.clinic_id = p_clinic and m.role = 'admin' and m.active) <= 1 then
    raise exception 'A clínica precisa de pelo menos um administrador ativo.' using errcode = '42501';
  end if;
  update public.lm_members set active = p_active, updated_at = now() where clinic_id = p_clinic and user_id = p_user;
  insert into public.lm_audit(clinic_id, user_id, email, role, op, coll, rec_id, device)
  values (p_clinic, auth.uid(), (select u.email from auth.users u where u.id = auth.uid()), 'admin',
          case when p_active then 'equipe_reativar' else 'equipe_desativar' end, 'equipe', v_email, v_role);
  return jsonb_build_object('user_id', p_user, 'active', p_active);
end $$;

-- ---------- auditoria e capacidade (administrador) ----------
create or replace function public.lm_audit_list(p_clinic uuid, p_before bigint, p_limit integer, p_user uuid, p_coll text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_admin(p_clinic);
  select coalesce(jsonb_agg(x.j order by x.id desc), '[]'::jsonb) into v from (
    select a.id, jsonb_build_object('id', a.id, 'at', a.at, 'user_id', a.user_id, 'email', a.email, 'role', a.role,
             'op', a.op, 'coll', a.coll, 'rec_id', a.rec_id, 'version_old', a.version_old,
             'version_new', a.version_new, 'device', a.device, 'has_old', a.data_old is not null) j
      from public.lm_audit a
     where a.clinic_id = p_clinic
       and (p_before is null or a.id < p_before)
       and (p_user is null or a.user_id = p_user)
       and (p_coll is null or a.coll = p_coll)
     order by a.id desc
     limit least(greatest(coalesce(p_limit, 100), 1), 500)
  ) x;
  return v;
end $$;

create or replace function public.lm_audit_old(p_clinic uuid, p_audit_id bigint)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_admin(p_clinic);
  select a.data_old into v from public.lm_audit a where a.clinic_id = p_clinic and a.id = p_audit_id;
  return v;
end $$;

create or replace function public.lm_stats(p_clinic uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v jsonb;
begin
  perform public.lm_require_admin(p_clinic);
  select jsonb_build_object(
    'records', (select count(*) from public.lm_records r where r.clinic_id = p_clinic and not r.deleted),
    'deleted', (select count(*) from public.lm_records r where r.clinic_id = p_clinic and r.deleted),
    'bytes', (select coalesce(sum(octet_length(r.data::text)), 0) from public.lm_records r where r.clinic_id = p_clinic),
    'audit_rows', (select count(*) from public.lm_audit a where a.clinic_id = p_clinic),
    'db_bytes', pg_database_size(current_database()),
    'by_coll', (select coalesce(jsonb_object_agg(x.coll, x.n), '{}'::jsonb) from
                 (select r.coll, count(*) n from public.lm_records r where r.clinic_id = p_clinic and not r.deleted group by r.coll) x)
  ) into v;
  return v;
end $$;

-- ---------- arquivos (Supabase Storage) ----------
-- Caminho dos arquivos: <id da clínica>/<chave>. Acesso conforme a área "files".
create or replace function public.lm_file_ok(p_name text, p_write boolean)
returns boolean language plpgsql stable security definer set search_path = '' as $$
declare v_clinic uuid;
begin
  begin
    v_clinic := split_part(p_name, '/', 1)::uuid;
  exception when others then
    return false;
  end;
  return public.lm_can(v_clinic, 'files', p_write);
end $$;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('lm-files', 'lm-files', false, 52428800,
        array['image/png','image/jpeg','image/gif','image/webp','application/pdf','text/plain','text/csv','application/json','text/markdown'])
on conflict (id) do nothing;

drop policy if exists "lm-files leitura" on storage.objects;
drop policy if exists "lm-files envio" on storage.objects;
drop policy if exists "lm-files atualizacao" on storage.objects;
drop policy if exists "lm-files exclusao" on storage.objects;
create policy "lm-files leitura" on storage.objects for select to authenticated
  using (bucket_id = 'lm-files' and public.lm_file_ok(name, false));
create policy "lm-files envio" on storage.objects for insert to authenticated
  with check (bucket_id = 'lm-files' and public.lm_file_ok(name, true));
create policy "lm-files atualizacao" on storage.objects for update to authenticated
  using (bucket_id = 'lm-files' and public.lm_file_ok(name, true))
  with check (bucket_id = 'lm-files' and public.lm_file_ok(name, true));
create policy "lm-files exclusao" on storage.objects for delete to authenticated
  using (bucket_id = 'lm-files' and public.lm_file_ok(name, true));

-- ---------- quem pode chamar cada função ----------
revoke execute on function
  public.lm_area(text, text), public.lm_role(uuid), public.lm_can(uuid, text, boolean),
  public.lm_require_member(uuid), public.lm_require_admin(uuid), public.lm_audit_trg(), public.lm_version_trg(),
  public.lm_whoami(), public.lm_create_clinic(text, text), public.lm_get_meta(uuid), public.lm_set_meta(uuid, jsonb),
  public.lm_versions(uuid), public.lm_changes(uuid, bigint), public.lm_pull(uuid, jsonb), public.lm_pull_coll(uuid, text),
  public.lm_put(uuid, text, text, jsonb, integer, text), public.lm_put_many(uuid, jsonb, text), public.lm_del(uuid, text, text, integer, text),
  public.lm_team(uuid), public.lm_member_upsert(uuid, text, text, text), public.lm_member_set_active(uuid, uuid, boolean),
  public.lm_audit_list(uuid, bigint, integer, uuid, text), public.lm_audit_old(uuid, bigint), public.lm_stats(uuid),
  public.lm_file_ok(text, boolean)
from public, anon;

grant execute on function
  public.lm_whoami(), public.lm_create_clinic(text, text), public.lm_get_meta(uuid), public.lm_set_meta(uuid, jsonb),
  public.lm_versions(uuid), public.lm_changes(uuid, bigint), public.lm_pull(uuid, jsonb), public.lm_pull_coll(uuid, text),
  public.lm_put(uuid, text, text, jsonb, integer, text), public.lm_put_many(uuid, jsonb, text), public.lm_del(uuid, text, text, integer, text),
  public.lm_team(uuid), public.lm_member_upsert(uuid, text, text, text), public.lm_member_set_active(uuid, uuid, boolean),
  public.lm_audit_list(uuid, bigint, integer, uuid, text), public.lm_audit_old(uuid, bigint), public.lm_stats(uuid),
  public.lm_file_ok(text, boolean)
to authenticated;

-- Fim da migração 0001.
