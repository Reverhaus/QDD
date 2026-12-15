-- QDD — esquema inicial para Supabase (PostgreSQL)
-- Principio: lo único que se comparte es el intervalo ocupado.
-- busy_blocks NO tiene título ni descripción a propósito.
-- Ejecutar en el SQL Editor del panel de Supabase. Revisar antes de producción.

create extension if not exists pgcrypto;

-- Perfil público mínimo de cada usuario (nombre visible para amigos)
create table if not exists public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null default 'Sin nombre'
    check (char_length(btrim(display_name)) between 1 and 60),
  created_at timestamptz not null default now()
);

-- Amistades: solicitud -> aceptada. Solo los amigos aceptados ven tus bloques.
create table if not exists public.friendships (
  requester_id uuid not null references public.profiles (id) on delete cascade,
  addressee_id uuid not null references public.profiles (id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  primary key (requester_id, addressee_id),
  check (requester_id <> addressee_id)
);
-- Impide duplicar la pareja en sentido inverso (A->B y B->A)
create unique index if not exists friendships_pair_idx
  on public.friendships (least(requester_id, addressee_id), greatest(requester_id, addressee_id));

-- Aceptar una solicitud solo puede cambiar status pending -> accepted.
-- Sin esto, la política de update dejaría al destinatario reescribir
-- requester_id y fabricarse una amistad aceptada con cualquiera.
create or replace function public.guard_friendship_update()
returns trigger
language plpgsql
as $$
begin
  if new.requester_id <> old.requester_id
     or new.addressee_id <> old.addressee_id
     or new.created_at <> old.created_at then
    raise exception 'friendship parties are immutable';
  end if;
  if not (old.status = 'pending' and new.status = 'accepted') then
    raise exception 'only pending -> accepted is allowed';
  end if;
  return new;
end;
$$;
drop trigger if exists friendships_guard_update on public.friendships;
create trigger friendships_guard_update
  before update on public.friendships
  for each row execute function public.guard_friendship_update();

-- Bloques ocupados OPACOS: solo inicio y fin, en UTC.
create table if not exists public.busy_blocks (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles (id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at),
  -- Un bloque es un hueco ocupado, no un bloqueo eterno (vacaciones largas caben).
  check (ends_at <= starts_at + interval '62 days')
);
create index if not exists busy_blocks_owner_time_idx
  on public.busy_blocks (owner_id, starts_at);
create index if not exists busy_blocks_ends_idx
  on public.busy_blocks (ends_at);

-- ¿Son amigos aceptados a y b?
create or replace function public.are_friends(a uuid, b uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.friendships f
    where f.status = 'accepted'
      and ((f.requester_id = a and f.addressee_id = b)
        or (f.requester_id = b and f.addressee_id = a))
  );
$$;

-- Alta automática de perfil al registrarse
create or replace function public.handle_new_user()
returns trigger
language plpgsql security definer set search_path = public
as $$
begin
  insert into public.profiles (id, display_name)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'display_name', 'Sin nombre'))
  on conflict (id) do nothing;
  return new;
end;
$$;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- Limpieza de lo pasado (QDD no es un historial).
-- Programar con pg_cron si está disponible en el proyecto, p. ej. diario:
--   select cron.schedule('qdd-cleanup', '17 4 * * *',
--     $$select public.cleanup_past_busy_blocks()$$);
create or replace function public.cleanup_past_busy_blocks()
returns void
language sql security definer set search_path = public
as $$
  delete from public.busy_blocks where ends_at < now();
$$;

-- Las funciones security definer no son RPC públicas: por defecto Postgres
-- da EXECUTE a PUBLIC y cualquiera con la clave anon podría llamarlas
-- (p. ej. lanzar la limpieza o sondear amistades conociendo UUIDs).
-- are_friends la necesitan las políticas RLS de usuarios autenticados;
-- la limpieza solo la ejecuta pg_cron / el dueño del proyecto.
revoke execute on function public.are_friends(uuid, uuid) from public, anon;
grant execute on function public.are_friends(uuid, uuid) to authenticated;
revoke execute on function public.cleanup_past_busy_blocks() from public, anon, authenticated;

-- ---------- Row Level Security: la seguridad vive aquí ----------
alter table public.profiles enable row level security;
alter table public.friendships enable row level security;
alter table public.busy_blocks enable row level security;

-- Perfiles: te ves a ti y a tus amigos aceptados; solo te editas a ti.
drop policy if exists "profiles_select_self_or_friend" on public.profiles;
create policy "profiles_select_self_or_friend" on public.profiles
  for select using (id = auth.uid() or public.are_friends(id, auth.uid()));
drop policy if exists "profiles_insert_self" on public.profiles;
create policy "profiles_insert_self" on public.profiles
  for insert with check (id = auth.uid());
drop policy if exists "profiles_update_self" on public.profiles;
create policy "profiles_update_self" on public.profiles
  for update using (id = auth.uid()) with check (id = auth.uid());

-- Amistades: las ven las dos partes; solicita quien invita;
-- acepta quien recibe; cualquiera de los dos puede borrar (rechazar/romper).
drop policy if exists "friendships_select_parties" on public.friendships;
create policy "friendships_select_parties" on public.friendships
  for select using (requester_id = auth.uid() or addressee_id = auth.uid());
drop policy if exists "friendships_insert_requester" on public.friendships;
create policy "friendships_insert_requester" on public.friendships
  for insert with check (requester_id = auth.uid() and status = 'pending');
drop policy if exists "friendships_update_addressee" on public.friendships;
create policy "friendships_update_addressee" on public.friendships
  for update using (addressee_id = auth.uid() and status = 'pending')
  with check (addressee_id = auth.uid() and status = 'accepted');
drop policy if exists "friendships_delete_parties" on public.friendships;
create policy "friendships_delete_parties" on public.friendships
  for delete using (requester_id = auth.uid() or addressee_id = auth.uid());

-- Bloques opacos: los lee el dueño y sus amigos aceptados;
-- solo el dueño crea, edita y borra los suyos.
drop policy if exists "busy_select_owner_or_friend" on public.busy_blocks;
create policy "busy_select_owner_or_friend" on public.busy_blocks
  for select using (owner_id = auth.uid() or public.are_friends(owner_id, auth.uid()));
drop policy if exists "busy_insert_owner" on public.busy_blocks;
create policy "busy_insert_owner" on public.busy_blocks
  for insert with check (owner_id = auth.uid());
drop policy if exists "busy_update_owner" on public.busy_blocks;
create policy "busy_update_owner" on public.busy_blocks
  for update using (owner_id = auth.uid()) with check (owner_id = auth.uid());
drop policy if exists "busy_delete_owner" on public.busy_blocks;
create policy "busy_delete_owner" on public.busy_blocks
  for delete using (owner_id = auth.uid());

-- Pendiente para siguientes versiones:
-- * Recurrencias: tabla busy_rules (patrón semanal) expandida en cliente,
--   o materializar bloques futuros con un job.
-- * Horario habitual de disponibilidad por persona.
-- * Pausar el compartir: columna profiles.sharing_paused y ajuste en la
--   política busy_select para que los amigos dejen de ver los bloques.
