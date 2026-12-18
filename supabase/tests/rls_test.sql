-- RLS-Tests (pgTAP). Ausführen mit: supabase test db
begin;
create extension if not exists pgtap with schema extensions;
set search_path = public, extensions;

select plan(24);

-- Testnutzer
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'anna@example.com'),
  ('22222222-2222-2222-2222-222222222222', 'ben@example.com'),
  ('33333333-3333-3333-3333-333333333333', 'eve@example.com');

create or replace function pg_temp.login(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('request.jwt.claim.sub', uid::text, true);
  execute 'set local role authenticated';
end $$;

-- Anna legt eine Liste mit Kategorie und Eintrag an
select pg_temp.login('11111111-1111-1111-1111-111111111111');
insert into lists (id, name) values ('aaaaaaaa-0000-0000-0000-000000000001', 'Einkauf');
insert into categories (id, list_id, name) values
  ('cccccccc-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001', 'Obst');
insert into categories (id, list_id, parent_id, name) values
  ('cccccccc-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001',
   'cccccccc-0000-0000-0000-000000000001', 'Äpfel');
insert into todo_items (id, list_id, category_id, title) values
  ('eeeeeeee-0000-0000-0000-000000000001', 'aaaaaaaa-0000-0000-0000-000000000001',
   'cccccccc-0000-0000-0000-000000000002', 'Boskop');

select is((select count(*)::int from lists), 1, 'Besitzerin sieht ihre Liste');
select lives_ok(
  $$insert into lists (id, name) values ('aaaaaaaa-0000-0000-0000-000000000001', 'Einkauf neu')
    on conflict (id) do update set name = excluded.name$$,
  'Upsert (wie die App) auf eigene Liste');
select lives_ok(
  $$insert into todo_items (id, list_id, title) values ('eeeeeeee-0000-0000-0000-000000000002', 'aaaaaaaa-0000-0000-0000-000000000001', 'Milch')
    on conflict (id) do update set title = excluded.title$$,
  'Upsert neuer Eintrag');
update lists set name = 'Einkauf';
select is((select role from list_members where user_id = auth.uid()), 'owner', 'Besitzerin automatisch Mitglied (owner)');
select is((select updated_by from todo_items where title = 'Boskop'), '11111111-1111-1111-1111-111111111111'::uuid, 'updated_by wird gesetzt');
select throws_ok(
  $$insert into lists (id, owner_id, name) values ('aaaaaaaa-0000-0000-0000-000000000009', '22222222-2222-2222-2222-222222222222', 'Fremd')$$,
  '42501', null, 'Liste für andere Person anlegen verboten');
select throws_ok(
  $$insert into list_members (list_id, user_id) values ('aaaaaaaa-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333')$$,
  '42501', null, 'Mitglieder direkt eintragen verboten');
select lives_ok($$delete from todo_items$$, 'Hard-Delete läuft ohne Fehler ...');
select is((select count(*)::int from todo_items), 2, '... löscht aber nichts (kein Delete-Policy)');

-- Eve (fremd) sieht und ändert nichts
reset role;
select pg_temp.login('33333333-3333-3333-3333-333333333333');
select is((select count(*)::int from lists), 0, 'Fremde sieht keine Listen');
select is((select count(*)::int from categories), 0, 'Fremde sieht keine Kategorien');
select is((select count(*)::int from todo_items), 0, 'Fremde sieht keine Einträge');
select is((select count(*)::int from list_members), 0, 'Fremde sieht keine Mitglieder');
update todo_items set title = 'gehackt';
update lists set name = 'gehackt';
select throws_ok(
  $$insert into todo_items (id, list_id, title) values ('eeeeeeee-0000-0000-0000-000000000009', 'aaaaaaaa-0000-0000-0000-000000000001', 'x')$$,
  '42501', null, 'Fremde kann keine Einträge in fremde Liste schreiben');
select throws_ok(
  $$insert into lists (id, name) values ('aaaaaaaa-0000-0000-0000-000000000001', 'Kollision')$$,
  '23505', null, 'Fremde kann bestehende Liste nicht per Insert übernehmen');

-- Ben wird Mitglied (in Phase 2 per QR-Einladung, hier direkt als Admin)
reset role;
insert into list_members (list_id, user_id) values
  ('aaaaaaaa-0000-0000-0000-000000000001', '22222222-2222-2222-2222-222222222222');
select is((select title from todo_items where id = 'eeeeeeee-0000-0000-0000-000000000001'), 'Boskop', 'Update durch Fremde hat nichts geändert');
select is((select name from lists), 'Einkauf', 'Listen-Update durch Fremde hat nichts geändert');

select pg_temp.login('22222222-2222-2222-2222-222222222222');
select is((select count(*)::int from todo_items), 2, 'Mitglied sieht Einträge');
update todo_items set is_completed = true;
select is((select bool_and(is_completed) from todo_items), true, 'Mitglied kann abhaken');
select throws_ok(
  $$update lists set deleted_at = now()$$,
  'P0001', 'Nur der Besitzer kann eine Liste löschen', 'Mitglied kann Liste nicht löschen');
select throws_ok(
  $$update todo_items set list_id = 'aaaaaaaa-0000-0000-0000-000000000009'$$,
  'P0001', 'list_id kann nicht geändert werden', 'list_id unveränderlich');

-- Soft-Delete kaskadiert
update categories set deleted_at = now() where id = 'cccccccc-0000-0000-0000-000000000001';
select is((select count(*)::int from categories where deleted_at is not null), 2, 'Unterkategorie mit gelöscht');
select is((select count(*)::int from todo_items where deleted_at is not null), 1, 'Einträge darin mit gelöscht');

reset role;
set local role anon;
select throws_ok($$select count(*) from todo_items$$, '42501', null, 'anon hat keinen Zugriff');

select * from finish();
rollback;
