-- Matzo: Schema für optionalen Cloud-Sync (Phase 1)
-- Grundsatz: Jede Tabelle hat RLS. Zugriff nur für Mitglieder einer Liste.
-- Eine "Liste" ist eine lokale Top-Level-Kategorie; ihre id = lokale uuid.

-- ---------------------------------------------------------------------------
-- Tabellen
-- ---------------------------------------------------------------------------

create table public.lists (
  id          uuid primary key,
  owner_id    uuid not null default auth.uid() references auth.users (id) on delete cascade,
  name        text not null check (char_length(name) between 1 and 200),
  icon_code   integer,
  order_num   integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz
);

create table public.list_members (
  list_id    uuid not null references public.lists (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  role       text not null default 'editor' check (role in ('owner', 'editor')),
  joined_at  timestamptz not null default now(),
  primary key (list_id, user_id)
);
create index list_members_user_idx on public.list_members (user_id);

create table public.categories (
  id          uuid primary key,
  list_id     uuid not null references public.lists (id) on delete cascade,
  parent_id   uuid,  -- null = direkt unter der Liste
  name        text not null check (char_length(name) between 1 and 200),
  icon_code   integer,
  order_num   integer not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  deleted_at  timestamptz,
  unique (id, list_id),
  -- Eltern-Kategorie muss in derselben Liste liegen
  foreign key (parent_id, list_id) references public.categories (id, list_id) on delete cascade
);
create index categories_list_updated_idx on public.categories (list_id, updated_at);

create table public.todo_items (
  id              uuid primary key,
  list_id         uuid not null references public.lists (id) on delete cascade,
  category_id     uuid,  -- null = direkt in der Liste
  title           text not null check (char_length(title) between 1 and 500),
  count           integer not null default 1,
  order_num       integer not null default 0,
  original_order  integer,
  is_completed    boolean not null default false,
  created_at      timestamptz not null default now(),
  completed_at    timestamptz,
  description     text check (char_length(description) <= 10000),
  links           jsonb check (links is null or jsonb_typeof(links) = 'array'),
  updated_by      uuid default auth.uid() references auth.users (id) on delete set null,
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz,
  foreign key (category_id, list_id) references public.categories (id, list_id) on delete cascade
);
create index todo_items_list_updated_idx on public.todo_items (list_id, updated_at);
create index lists_updated_idx on public.lists (updated_at);

-- ---------------------------------------------------------------------------
-- Hilfsfunktion für RLS
-- ---------------------------------------------------------------------------

create or replace function public.is_list_member(p_list_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.list_members m
    where m.list_id = p_list_id and m.user_id = auth.uid()
  );
$$;

revoke all on function public.is_list_member(uuid) from public, anon;
grant execute on function public.is_list_member(uuid) to authenticated;

-- ---------------------------------------------------------------------------
-- Trigger
-- ---------------------------------------------------------------------------

-- updated_at immer Serverzeit (clock_timestamp: eindeutig je Zeile);
-- list_id/owner_id unveränderlich
create or replace function public.tg_before_write()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := clock_timestamp();
  if tg_op = 'UPDATE' then
    if tg_table_name = 'lists' then
      if new.owner_id is distinct from old.owner_id then
        raise exception 'owner_id kann nicht geändert werden';
      end if;
      if new.deleted_at is distinct from old.deleted_at
         and old.owner_id is distinct from auth.uid() then
        raise exception 'Nur der Besitzer kann eine Liste löschen';
      end if;
    elsif new.list_id is distinct from old.list_id then
      raise exception 'list_id kann nicht geändert werden';
    end if;
  end if;
  if tg_table_name = 'todo_items' then
    new.updated_by := auth.uid();
  end if;
  return new;
end;
$$;

create trigger lists_before_write before insert or update on public.lists
  for each row execute function public.tg_before_write();
create trigger categories_before_write before insert or update on public.categories
  for each row execute function public.tg_before_write();
create trigger todo_items_before_write before insert or update on public.todo_items
  for each row execute function public.tg_before_write();

-- Besitzer wird beim Anlegen automatisch Mitglied
create or replace function public.tg_list_add_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.list_members (list_id, user_id, role)
  values (new.id, new.owner_id, 'owner')
  on conflict do nothing;
  return new;
end;
$$;

create trigger lists_add_owner after insert on public.lists
  for each row execute function public.tg_list_add_owner();

-- Soft-Delete kaskadieren: Liste -> alles darin; Kategorie -> Unterkategorien + Einträge
create or replace function public.tg_cascade_soft_delete()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.deleted_at is null or old.deleted_at is not null then
    return null;
  end if;

  if tg_table_name = 'lists' then
    update public.categories set deleted_at = new.deleted_at
      where list_id = new.id and deleted_at is null;
    update public.todo_items set deleted_at = new.deleted_at
      where list_id = new.id and deleted_at is null;
  else
    with recursive sub as (
      select new.id as id
      union all
      select c.id from public.categories c join sub on c.parent_id = sub.id
      where c.list_id = new.list_id
    )
    update public.categories set deleted_at = new.deleted_at
      where id in (select id from sub) and id <> new.id and deleted_at is null;

    with recursive sub as (
      select new.id as id
      union all
      select c.id from public.categories c join sub on c.parent_id = sub.id
      where c.list_id = new.list_id
    )
    update public.todo_items set deleted_at = new.deleted_at
      where category_id in (select id from sub) and deleted_at is null;
  end if;
  return null;
end;
$$;

create trigger lists_cascade_soft_delete after update of deleted_at on public.lists
  for each row execute function public.tg_cascade_soft_delete();
create trigger categories_cascade_soft_delete after update of deleted_at on public.categories
  for each row execute function public.tg_cascade_soft_delete();

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------

alter table public.lists        enable row level security;
alter table public.list_members enable row level security;
alter table public.categories   enable row level security;
alter table public.todo_items   enable row level security;

-- Anonyme Nutzer bekommen gar nichts
revoke all on public.lists, public.list_members, public.categories, public.todo_items from anon;

-- lists
create policy lists_select on public.lists for select to authenticated
  using (owner_id = auth.uid() or public.is_list_member(id));
create policy lists_insert on public.lists for insert to authenticated
  with check (owner_id = auth.uid());
create policy lists_update on public.lists for update to authenticated
  using (public.is_list_member(id))
  with check (public.is_list_member(id));
-- Kein Hard-Delete über die API (Soft-Delete über deleted_at)

-- list_members: sehen nur Mitglieder derselben Liste; Eintragen nur per Trigger/Funktion
create policy list_members_select on public.list_members for select to authenticated
  using (public.is_list_member(list_id));
create policy list_members_delete on public.list_members for delete to authenticated
  using (
    role <> 'owner' and (
      user_id = auth.uid()
      or exists (select 1 from public.lists l where l.id = list_id and l.owner_id = auth.uid())
    )
  );

-- categories
create policy categories_select on public.categories for select to authenticated
  using (public.is_list_member(list_id));
create policy categories_insert on public.categories for insert to authenticated
  with check (public.is_list_member(list_id));
create policy categories_update on public.categories for update to authenticated
  using (public.is_list_member(list_id))
  with check (public.is_list_member(list_id));

-- todo_items
create policy todo_items_select on public.todo_items for select to authenticated
  using (public.is_list_member(list_id));
create policy todo_items_insert on public.todo_items for insert to authenticated
  with check (public.is_list_member(list_id));
create policy todo_items_update on public.todo_items for update to authenticated
  using (public.is_list_member(list_id))
  with check (public.is_list_member(list_id));
