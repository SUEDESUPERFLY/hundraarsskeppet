-- Genomgång december 2026: tryggare chattnivåer, fullständig radering, gallring och ett riktigt livstecken.
--
-- Chattnivån har nu två delar: taket som skeppets vuxna sätter (social_cap) och förälderns val (social_parent).
-- Den strängaste av dem gäller (social). Ett barn som själv hittar på en föräldra-PIN kan alltså aldrig höja sig över taket,
-- och en skeppsvuxen kan inte råka häva det en förälder har valt.
alter table public.hs_players add column if not exists social_cap text not null default 'friends';
alter table public.hs_players add column if not exists social_parent text;
alter table public.hs_players drop constraint if exists hs_players_social_cap_chk;
alter table public.hs_players add constraint hs_players_social_cap_chk check (social_cap in ('all', 'friends', 'off') and (social_parent is null or social_parent in ('all', 'friends', 'off')));
update public.hs_players set social_cap = social;
alter table public.hs_players alter column social set default 'friends';   -- nya figurer börjar försiktigt

create or replace function public.hs_social_min(a text, b text) returns text language sql immutable set search_path = '' as $$
select case when 'off' in (a, coalesce(b, a)) then 'off' when 'friends' in (a, coalesce(b, a)) then 'friends' else 'all' end $$;
revoke all on function public.hs_social_min(text, text) from public, anon, authenticated;

create or replace function public.hs_admin_social(p_id uuid, p_secret text, p_target uuid, p_social text, p_clear_pin boolean) returns text
language plpgsql security definer set search_path = public, extensions as $$
begin
perform hs_admin(p_id, p_secret);
if p_social is not null then
  if p_social not in ('all', 'friends', 'off') then raise exception 'social'; end if;
  update hs_players set social_cap = p_social, social = hs_social_min(p_social, social_parent) where id = p_target;
end if;
if coalesce(p_clear_pin, false) then update hs_players set parent_pin = null, pin_fail = 0, pin_until = null where id = p_target; end if;
return 'ok';
end $$;

-- PIN-koden sparas som bcrypt-hash (långsam att gissa), inte som en enkel sha256.
create or replace function public.hs_parent_set(p_id uuid, p_secret text, p_pin text, p_social text, p_new_pin text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r record;
begin
perform hs_auth0(p_id, p_secret);
select parent_pin, pin_fail, pin_until, social_cap into r from hs_players where id = p_id for update;
if r.pin_until is not null and r.pin_until > now() then return jsonb_build_object('ok', false, 'err', 'pin_wait'); end if;
if r.parent_pin is null then
  if p_new_pin is null or p_new_pin = '' then return jsonb_build_object('ok', false, 'err', 'pin_new'); end if;
elsif p_pin is null or r.parent_pin <> crypt(p_pin, r.parent_pin) then
  if r.pin_fail + 1 >= 5 then
    update hs_players set pin_fail = 0, pin_until = now() + interval '15 minutes' where id = p_id;
    return jsonb_build_object('ok', false, 'err', 'pin_wait');
  end if;
  update hs_players set pin_fail = r.pin_fail + 1 where id = p_id;
  return jsonb_build_object('ok', false, 'err', 'pin', 'left', 4 - r.pin_fail);
end if;
if p_new_pin is not null and p_new_pin <> '' and p_new_pin !~ '^[0-9]{4,8}$' then return jsonb_build_object('ok', false, 'err', 'pin_format'); end if;
if p_social is not null and p_social not in ('all', 'friends', 'off') then return jsonb_build_object('ok', false, 'err', 'social'); end if;
if p_social is not null and hs_social_min(r.social_cap, p_social) <> p_social then return jsonb_build_object('ok', false, 'err', 'cap', 'cap', r.social_cap); end if;
update hs_players set pin_fail = 0, pin_until = null, social_parent = coalesce(p_social, social_parent),
  social = hs_social_min(social_cap, coalesce(p_social, social_parent)),
  parent_pin = case when p_new_pin is null then parent_pin when p_new_pin = '' then null else crypt(p_new_pin, gen_salt('bf', 8)) end
  where id = p_id;
return (select jsonb_build_object('ok', true, 'social', social, 'cap', social_cap, 'pin', parent_pin is not null) from hs_players where id = p_id);
end $$;

create or replace function public.hs_load(p_id uuid, p_secret text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r record;
begin
perform hs_auth0(p_id, p_secret);
select save, pub, status, is_admin, social, social_cap, parent_pin is not null as pin into r from hs_players where id = p_id;
return jsonb_build_object('save', r.save, 'pub', r.pub, 'status', r.status, 'admin', r.is_admin, 'closed', true, 'social', r.social, 'cap', r.social_cap, 'pin', r.pin);
end $$;

create or replace function public.hs_friends(p_id uuid, p_secret text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb;
begin
perform hs_auth(p_id, p_secret);
r := jsonb_build_object('friends', (select coalesce(jsonb_agg(f.b), '[]'::jsonb) from hs_friend f where f.a = p_id and exists (select 1 from hs_friend g where g.a = f.b and g.b = p_id)));
r := r || jsonb_build_object('out', (select coalesce(jsonb_agg(f.b), '[]'::jsonb) from hs_friend f where f.a = p_id and not exists (select 1 from hs_friend g where g.a = f.b and g.b = p_id)));
r := r || jsonb_build_object('in', (select coalesce(jsonb_agg(jsonb_build_object('id', f.a, 'n', p.name)), '[]'::jsonb) from hs_friend f join hs_players p on p.id = f.a where f.b = p_id and p.status = 'ok' and not exists (select 1 from hs_friend g where g.a = p_id and g.b = f.a) and not exists (select 1 from hs_block k where k.a = p_id and k.b = f.a)));
r := r || jsonb_build_object('blocked', (select coalesce(jsonb_agg(k.b), '[]'::jsonb) from hs_block k where k.a = p_id), 'admin', (select is_admin from hs_players where id = p_id));
r := r || (select jsonb_build_object('social', social, 'cap', social_cap, 'pin', parent_pin is not null) from hs_players where id = p_id);
return r;
end $$;

create or replace function public.hs_admin_overview(p_id uuid, p_secret text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r jsonb;
begin
perform hs_admin(p_id, p_secret);
r := jsonb_build_object('pending', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'n', name, 't', created_at) order by created_at), '[]'::jsonb) from hs_players where status = 'pending'));
r := r || jsonb_build_object('reports', (select coalesce(jsonb_agg(jsonb_build_object('id', r2.id, 'from', coalesce(a.name, '?'), 'target', r2.target, 'n', coalesce(b.name, '?'), 'body', r2.body, 'msg', r2.msg_id, 'reason', r2.reason, 't', r2.created_at) order by r2.id), '[]'::jsonb) from hs_report r2 left join hs_players a on a.id = r2.reporter left join hs_players b on b.id = r2.target where r2.handled_at is null));
r := r || jsonb_build_object('players', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'n', name, 'status', status, 'admin', is_admin, 'seen', seen_at, 't', created_at, 'social', social, 'cap', social_cap, 'par', social_parent, 'pin', parent_pin is not null) order by created_at), '[]'::jsonb) from hs_players));
return r;
end $$;

-- Radera figuren: även enhetens anonyma inloggning och namnet på eventuella bandklippningar försvinner.
create or replace function public.hs_delete_me(p_id uuid, p_secret text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare v_uids uuid[];
begin
  perform hs_auth0(p_id, p_secret);
  select coalesce(array_agg(auth_uid), '{}') into v_uids from hs_session where player = p_id;
  update hs_ship set state = jsonb_set(state, '{cut}', (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(state->'cut') e where e.value->>'id' is distinct from p_id::text)), version = version + 1
    where id = 1 and jsonb_typeof(state->'cut') = 'object' and state->>'cut' like '%' || p_id::text || '%';
  delete from hs_players where id = p_id;
  delete from auth.users where id = any(v_uids) and is_anonymous;
end $$;

-- Gallring: chatt äldre än 30 dagar, och anonyma inloggningar som inte hört till någon figur på 30 dagar.
create or replace function public.hs_cleanup() returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from hs_chat where created_at < now() - interval '30 days';
  delete from auth.users u where u.is_anonymous and coalesce(u.last_sign_in_at, u.created_at) < now() - interval '30 days' and not exists (select 1 from hs_session s where s.auth_uid = u.id);
end $$;
revoke all on function public.hs_cleanup() from public, anon, authenticated;

-- Livstecken från GitHub varje dag: en riktig skrivning i databasen, och gallringen på köpet.
create table if not exists public.hs_beat (id int primary key check (id = 1), at timestamptz not null, n bigint not null default 0);
alter table public.hs_beat enable row level security;
revoke all on table public.hs_beat from anon, authenticated;
create or replace function public.hs_ping() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  if exists (select 1 from hs_beat where id = 1 and at > now() - interval '1 minute') then return jsonb_build_object('ok', true); end if;
  insert into hs_beat (id, at, n) values (1, now(), 1) on conflict (id) do update set at = excluded.at, n = hs_beat.n + 1 returning n into r;
  perform hs_cleanup();
  return jsonb_build_object('ok', true, 'n', r.n);
end $$;
revoke all on function public.hs_ping() from public;
grant execute on function public.hs_ping() to anon, authenticated;
