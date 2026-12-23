-- Wer einen zweiten Faktor eingerichtet hat, kommt nur mit ihm an seine Daten.
create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;
create function private.second_factor_ok() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal1') = 'aal2'
      or not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified');
$$;
revoke all on function private.second_factor_ok() from public, anon;
grant execute on function private.second_factor_ok() to authenticated;
create policy "second factor" on public.records as restrictive for all to authenticated
  using ((select private.second_factor_ok())) with check ((select private.second_factor_ok()));
