-- Spend: live family sync.
-- Run this once in your Supabase project: SQL Editor -> New query -> paste -> Run.
-- Also turn on Authentication -> Sign In / Providers -> "Allow anonymous sign-ins".
--
-- Each phone signs in anonymously (no email or password). A family is a short
-- invite code. You can only read the rows of families you have joined, and only
-- change your own row.

create table if not exists public.families (
  id         uuid primary key default gen_random_uuid(),
  code       text unique not null,
  created_at timestamptz not null default now()
);

create table if not exists public.members (
  family_id  uuid not null references public.families(id) on delete cascade,
  user_id    uuid not null default auth.uid(),
  name       text not null,
  snapshot   jsonb not null,
  updated_at timestamptz not null default now(),
  primary key (family_id, user_id)
);

alter table public.families enable row level security;
alter table public.members  enable row level security;

-- Which families the signed-in phone belongs to (security definer, so the
-- policies below don't call themselves).
create or replace function public.my_families()
returns setof uuid language sql stable security definer set search_path = public as $$
  select family_id from public.members where user_id = auth.uid()
$$;

drop policy if exists "members of my families" on public.members;
create policy "members of my families" on public.members
  for select to authenticated using (family_id in (select public.my_families()));

drop policy if exists "update my own row" on public.members;
create policy "update my own row" on public.members
  for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "leave a family" on public.members;
create policy "leave a family" on public.members
  for delete to authenticated using (user_id = auth.uid());

drop policy if exists "my families" on public.families;
create policy "my families" on public.families
  for select to authenticated using (id in (select public.my_families()));

-- Start a family; returns its invite code.
create or replace function public.create_family(p_name text, p_snapshot jsonb)
returns text language plpgsql security definer set search_path = public as $$
declare
  fid uuid;
  c   text;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  loop
    c := upper(substr(md5(random()::text || clock_timestamp()::text || auth.uid()::text), 1, 10));
    begin
      insert into public.families(code) values (c) returning id into fid;
      exit;
    exception when unique_violation then
      -- try another code
    end;
  end loop;
  insert into public.members(family_id, user_id, name, snapshot)
    values (fid, auth.uid(), left(p_name, 40), p_snapshot);
  return c;
end $$;

-- Join with an invite code (or rejoin after the phone signed in again).
create or replace function public.join_family(p_code text, p_name text, p_snapshot jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  fid uuid;
begin
  if auth.uid() is null then raise exception 'Not signed in'; end if;
  select id into fid from public.families where code = upper(regexp_replace(p_code, '[^A-Za-z0-9]', '', 'g'));
  if fid is null then raise exception 'Family code not found'; end if;
  insert into public.members(family_id, user_id, name, snapshot)
    values (fid, auth.uid(), left(p_name, 40), p_snapshot)
    on conflict (family_id, user_id)
    do update set name = excluded.name, snapshot = excluded.snapshot, updated_at = now();
  -- Same phone signed in again: drop its old row so it isn't listed twice.
  delete from public.members
    where family_id = fid and user_id <> auth.uid()
      and snapshot->>'id' is not null and snapshot->>'id' = p_snapshot->>'id';
  return fid;
end $$;

revoke all on function public.create_family(text, jsonb) from public, anon;
revoke all on function public.join_family(text, text, jsonb) from public, anon;
revoke all on function public.my_families() from public, anon;
grant execute on function public.create_family(text, jsonb) to authenticated;
grant execute on function public.join_family(text, text, jsonb) to authenticated;
grant execute on function public.my_families() to authenticated;
grant select, update, delete on public.members to authenticated;
grant select on public.families to authenticated;
