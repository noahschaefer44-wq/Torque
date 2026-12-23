-- Aufgaben, die Watt an Claude weitergibt. Lesbar, weil Claude sie lesen muss, und nur so lange da, bis die App die Lösung hat.
create table public.relay_tasks (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  title text not null check (length(title) between 1 and 200),
  task text not null check (length(task) between 1 and 60000),
  answer text check (length(answer) <= 200000),
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
create index relay_tasks_user on public.relay_tasks (user_id, created_at);
alter table public.relay_tasks enable row level security;
create policy "own tasks select" on public.relay_tasks for select to authenticated using ((select auth.uid()) = user_id);
create policy "own tasks insert" on public.relay_tasks for insert to authenticated with check ((select auth.uid()) = user_id and answer is null and answered_at is null);
create policy "own tasks delete" on public.relay_tasks for delete to authenticated using ((select auth.uid()) = user_id);
create policy "second factor" on public.relay_tasks as restrictive for all to authenticated
  using ((select private.second_factor_ok())) with check ((select private.second_factor_ok()));
revoke all on table public.relay_tasks from public, anon, authenticated;
grant select, insert, delete on table public.relay_tasks to authenticated;
grant select, update on table public.relay_tasks to service_role;

create function private.relay_limit() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('relay' || new.user_id::text, 0));
  delete from public.relay_tasks t where t.user_id = new.user_id and t.created_at < pg_catalog.now() - interval '30 days';
  if (select pg_catalog.count(*) from public.relay_tasks t where t.user_id = new.user_id) >= 50 then
    raise exception 'relay_limit' using errcode = 'P0001';
  end if;
  new.created_at := pg_catalog.now();
  return new;
end $$;
revoke all on function private.relay_limit() from public, anon, authenticated;
create trigger relay_limit before insert on public.relay_tasks for each row execute function private.relay_limit();

-- Ein Zugang je Person. Vom Geheimnis liegt hier nur der Hash.
create table private.relay_links (
  user_id uuid primary key references auth.users (id) on delete cascade,
  client_id text not null unique,
  secret_hash text not null,
  created_at timestamptz not null default now(),
  used_at timestamptz
);
create table private.relay_grants (
  hash text primary key,
  user_id uuid not null references private.relay_links (user_id) on delete cascade,
  kind text not null check (kind in ('code', 'access', 'refresh')),
  challenge text,
  redirect_uri text,
  expires_at timestamptz not null
);
create index relay_grants_user on private.relay_grants (user_id);
revoke all on table private.relay_links, private.relay_grants from public, anon, authenticated;

create function private.sha(t text) returns text language sql immutable set search_path = '' as $$
  select pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(t, 'UTF8')), 'hex') $$;
revoke all on function private.sha(text) from public, anon, authenticated;

-- Neuer Zugang. Das Geheimnis kommt nur dieses eine Mal zurück, ein alter Zugang verfällt.
create function public.relay_connect() returns table (client_id text, client_secret text)
language plpgsql security definer set search_path = '' as $$
declare who uuid := auth.uid(); cid text; sec text;
begin
  if who is null or not private.second_factor_ok() then raise exception 'not_allowed' using errcode = '42501'; end if;
  cid := 'torque-' || pg_catalog.encode(extensions.gen_random_bytes(9), 'hex');
  sec := 'tq_' || pg_catalog.encode(extensions.gen_random_bytes(32), 'hex');
  delete from private.relay_links l where l.user_id = who;
  insert into private.relay_links (user_id, client_id, secret_hash) values (who, cid, private.sha(sec));
  return query select cid, sec;
end $$;
create function public.relay_disconnect() returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null or not private.second_factor_ok() then raise exception 'not_allowed' using errcode = '42501'; end if;
  delete from private.relay_links l where l.user_id = auth.uid();
end $$;
create function public.relay_status() returns table (client_id text, used_at timestamptz) language sql stable security definer set search_path = '' as $$
  select l.client_id, l.used_at from private.relay_links l where l.user_id = auth.uid() and private.second_factor_ok() $$;
revoke all on function public.relay_connect(), public.relay_disconnect(), public.relay_status() from public, anon;
grant execute on function public.relay_connect(), public.relay_disconnect(), public.relay_status() to authenticated;

-- Ab hier nur für die Edge Function.
create function public.relay_issue(p_user uuid, p_kind text, p_hash text, p_seconds int, p_challenge text default null, p_redirect text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from private.relay_grants g where g.user_id = p_user and g.expires_at < pg_catalog.now();
  insert into private.relay_grants values (p_hash, p_user, p_kind, p_challenge, p_redirect, pg_catalog.now() + pg_catalog.make_interval(secs => p_seconds));
end $$;
create function public.relay_client(p_client text) returns uuid language sql stable security definer set search_path = '' as $$
  select l.user_id from private.relay_links l where l.client_id = p_client $$;
create function public.relay_secret(p_hash text) returns uuid language sql security definer set search_path = '' as $$
  update private.relay_links l set used_at = pg_catalog.now() where l.secret_hash = p_hash returning l.user_id $$;
create function public.relay_access(p_hash text) returns uuid language sql security definer set search_path = '' as $$
  update private.relay_links l set used_at = pg_catalog.now()
  from private.relay_grants g where g.hash = p_hash and g.kind = 'access' and g.expires_at > pg_catalog.now() and l.user_id = g.user_id
  returning l.user_id $$;
-- Codes und Erneuerungen gelten genau einmal.
create function public.relay_redeem(p_kind text, p_hash text) returns table (user_id uuid, challenge text, redirect_uri text)
language sql security definer set search_path = '' as $$
  delete from private.relay_grants g where g.hash = p_hash and g.kind = p_kind and p_kind in ('code', 'refresh') and g.expires_at > pg_catalog.now()
  returning g.user_id, g.challenge, g.redirect_uri $$;
do $$ declare f text; begin
  foreach f in array array['relay_issue(uuid,text,text,int,text,text)', 'relay_client(text)', 'relay_secret(text)', 'relay_access(text)', 'relay_redeem(text,text)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon, authenticated';
    execute 'grant execute on function public.' || f || ' to service_role';
  end loop;
end $$;
