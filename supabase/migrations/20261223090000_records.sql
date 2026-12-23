-- Verschlüsselte Sync-Datensätze. Der Server sieht nur Chiffretext, Art, Zeit und Größe.
create sequence public.records_seq as bigint;

create table public.records (
  user_id uuid not null default auth.uid() references auth.users (id) on delete cascade,
  id uuid not null,
  kind text not null check (kind in ('journal', 'memory', 'settings')),
  data text not null check (length(data) < 400000),
  deleted boolean not null default false,
  updated_at timestamptz not null default now(),
  seq bigint not null,
  primary key (user_id, id)
);
alter sequence public.records_seq owned by public.records.seq;
create index records_user_seq on public.records (user_id, seq);

-- Setzt Zeit und Folgenummer und begrenzt die Zeilen je Person.
create function public.records_stamp() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- Schreibvorgänge einer Person nacheinander, sonst könnte ein Gerät beim Abholen nach seq eine später
  -- abgeschlossene, kleinere Nummer übersehen. Hält auch die Zählung unten korrekt.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(new.user_id::text, 0));
  if tg_op = 'INSERT'
     and not exists (select 1 from public.records r where r.user_id = new.user_id and r.id = new.id)
     and (select pg_catalog.count(*) from public.records r where r.user_id = new.user_id) >= 20000 then
    raise exception 'record_limit' using errcode = 'P0001';
  end if;
  new.updated_at := pg_catalog.now();
  new.seq := pg_catalog.nextval('public.records_seq'::pg_catalog.regclass);
  return new;
end $$;
revoke all on function public.records_stamp() from public, anon, authenticated;

create trigger records_stamp before insert or update on public.records
for each row execute function public.records_stamp();

alter table public.records enable row level security;
create policy "own rows select" on public.records for select to authenticated using ((select auth.uid()) = user_id);
create policy "own rows insert" on public.records for insert to authenticated with check ((select auth.uid()) = user_id);
create policy "own rows update" on public.records for update to authenticated using ((select auth.uid()) = user_id) with check ((select auth.uid()) = user_id);
create policy "own rows delete" on public.records for delete to authenticated using ((select auth.uid()) = user_id);

revoke all on table public.records from public, anon, authenticated;
revoke all on sequence public.records_seq from public, anon, authenticated;
grant select, insert, update, delete on table public.records to authenticated;
