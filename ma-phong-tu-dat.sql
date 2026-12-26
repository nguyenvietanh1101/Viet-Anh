-- Chay mot lan trong Supabase SQL Editor.
-- Admin tu dat ma phong; giu quyen ket thuc va tao cuoc moi cua thanh vien.
-- Khong xoa du lieu, khong thay doi lc_read hay cau hinh Supabase.
begin;

create or replace function lc_private.guest_game_change(o jsonb, n jsonb)
returns boolean
language plpgsql
set search_path = ''
as $$
declare
  oldg jsonb;
  newg jsonb;
  oldplayers jsonb;
  newplayers jsonb;
  oldp jsonb;
  newp jsonb;
  i integer;
  ids text[] := array[]::text[];
  pid text;
begin
  if o is null or n is null then return false; end if;
  oldg := o->'current';
  newg := n->'current';
  if jsonb_typeof(oldg) is distinct from 'object'
     or jsonb_typeof(newg) is distinct from 'object'
     or (o-'current'-'archives') is distinct from (n-'current'-'archives')
  then return false; end if;

  -- Ket thuc: chi duoc thay doi truong ended. Diem, ten, anh va lich su giu nguyen.
  if oldg->'ended' = 'null'::jsonb then
    return (o-'current') is not distinct from (n-'current')
       and (oldg-'ended') is not distinct from (newg-'ended')
       and jsonb_typeof(newg->'ended') = 'number'
       and (newg->>'ended') ~ '^[0-9]+$'
       and (newg->>'ended')::numeric between (oldg->>'started')::numeric and 4102444800000;
  end if;

  -- Tao cuoc moi: bat buoc cuoc cu da ket thuc, luu nguyen ven cuoc cu.
  if jsonb_typeof(oldg->'ended') is distinct from 'number'
     or n->'archives' is distinct from ((o->'archives') || jsonb_build_array(oldg))
     or (newg-'id'-'started'-'ended'-'players'-'rounds'-'rate') <> '{}'::jsonb
     or jsonb_typeof(newg->'id') is distinct from 'string'
     or (newg->>'id') !~ '^[A-Za-z0-9_-]{1,100}$'
     or newg->>'id' = oldg->>'id'
     or exists(select 1 from jsonb_array_elements(o->'archives') as item where item->>'id' = newg->>'id')
     or newg->'ended' is distinct from 'null'::jsonb
     or newg->'rounds' is distinct from '[]'::jsonb
     or newg->'rate' is distinct from oldg->'rate'
     or jsonb_typeof(newg->'started') is distinct from 'number'
     or (newg->>'started') !~ '^[0-9]+$'
     or (newg->>'started')::numeric not between (oldg->>'ended')::numeric and 4102444800000
     or jsonb_typeof(newg->'players') is distinct from 'array'
  then return false; end if;

  -- Chi giu nhung nguoi dang tham gia, dung thu tu, ten va anh.
  select coalesce(jsonb_agg(p order by ord), '[]'::jsonb) into oldplayers
  from jsonb_array_elements(oldg->'players') with ordinality as t(p, ord)
  where p->'active' = 'true'::jsonb;
  newplayers := newg->'players';
  if jsonb_array_length(oldplayers) not between 2 and 5
      or jsonb_array_length(newplayers) <> jsonb_array_length(oldplayers)
  then return false; end if;

  for i in 0..jsonb_array_length(oldplayers)-1 loop
    oldp := oldplayers->i;
    newp := newplayers->i;
    pid := newp->>'id';
    if jsonb_typeof(newp) is distinct from 'object'
       or jsonb_typeof(newp->'id') is distinct from 'string'
       or pid !~ '^[A-Za-z0-9_-]{1,100}$'
       or pid = any(ids)
       or exists(select 1 from jsonb_array_elements(oldg->'players') as p where p->>'id' = pid)
       or (newp-'id') is distinct from (oldp-'id')
    then return false; end if;
    ids := array_append(ids,pid);
  end loop;
  return true;
exception when others then return false;
end;
$$;

revoke all on function lc_private.guest_game_change(jsonb,jsonb) from public, anon, authenticated;

create or replace function public.lc_write(p_room_code text,p_version bigint,p_state jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r lc_private.room%rowtype;
  is_admin boolean;
  old_code text;
begin
  select * into r from lc_private.room where singleton=true for update;
  if not found then raise exception 'ACCESS_DENIED'; end if;
  is_admin := r.admin_id is not null and auth.uid() is not null and auth.uid()=r.admin_id;
  if not is_admin and (p_room_code is null or p_room_code <> r.code) then raise exception 'ACCESS_DENIED'; end if;
  if p_version is distinct from r.version then raise exception 'VERSION_CONFLICT'; end if;
  if p_state is null or jsonb_typeof(p_state) is distinct from 'object'
     or p_state-'current'-'archives'-'photos' <> '{}'::jsonb
     or not(p_state?'current')
     or jsonb_typeof(p_state->'archives') is distinct from 'array'
     or jsonb_typeof(p_state->'photos') is distinct from 'object'
     or octet_length(p_state::text)>3500000
  then raise exception 'INVALID_STATE'; end if;

  if not is_admin and not (
     coalesce(lc_private.guest_round_change(r.state,p_state),false)
     or coalesce(lc_private.guest_game_change(r.state,p_state),false)
  ) then raise exception 'ADMIN_ONLY_OR_INVALID_ROUND'; end if;

  old_code := r.code;
  update lc_private.room set version=version+1,state=p_state where singleton=true;
  select * into r from lc_private.room where singleton=true;

  -- Moi thay doi cuoc choi deu giu ma do Admin tu dat,
  -- ke ca khi trigger cu tu dong dat ma theo ngay tao cuoc.
  if r.code is distinct from old_code then
    update lc_private.room set code=old_code where singleton=true;
    select * into r from lc_private.room where singleton=true;
    if r.code is distinct from old_code then raise exception 'ROOM_CODE_TRIGGER_CONFLICT'; end if;
  end if;

  return jsonb_build_object('state',r.state,'version',r.version,'role',case when is_admin then 'admin' else 'guest' end,'code',case when is_admin then r.code else null end);
end;
$$;
revoke all on function public.lc_write(text,bigint,jsonb) from public, anon, authenticated;
grant execute on function public.lc_write(text,bigint,jsonb) to anon, authenticated;
-- Tu kiem tra phan quyen bang du lieu gia lap, khong sua phong that.
do $test$
declare
  original jsonb := '{"current":{"id":"g1","started":1000,"ended":null,"players":[{"id":"p1","name":"A","active":true,"photo":"avatar1"},{"id":"p2","name":"B","active":true}],"rounds":[{"id":"r1","time":1100,"scores":{"p1":5,"p2":-5},"auto":"p2"}],"rate":1000},"archives":[],"photos":{"avatar1":"example"}}'::jsonb;
  finished jsonb;
  restarted jsonb;
begin
  finished := jsonb_set(original,'{current,ended}','1200'::jsonb);
  restarted := jsonb_set(finished,'{archives}',jsonb_build_array(finished->'current'));
  restarted := jsonb_set(restarted,'{current}','{"id":"g2","started":1300,"ended":null,"players":[{"id":"p3","name":"A","active":true,"photo":"avatar1"},{"id":"p4","name":"B","active":true}],"rounds":[],"rate":1000}'::jsonb);
  if lc_private.guest_game_change(original,finished) is distinct from true
     or lc_private.guest_game_change(finished,restarted) is distinct from true
     or lc_private.guest_game_change(original,jsonb_set(finished,'{current,rounds}','[]'::jsonb)) is distinct from false
     or lc_private.guest_game_change(finished,jsonb_set(restarted,'{archives}','[]'::jsonb)) is distinct from false
     or lc_private.guest_game_change(finished,jsonb_set(restarted,'{current,players,0,name}','"X"'::jsonb)) is distinct from false
     or lc_private.guest_game_change(finished,jsonb_set(restarted,'{photos}','{}'::jsonb)) is distinct from false
  then raise exception 'GUEST_LIFECYCLE_SELF_TEST_FAILED'; end if;
end;
$test$;
-- Chi Admin duoc tu dat ma. Kiem tra version de tranh ghi de thay doi tu thiet bi khac.
create or replace function public.lc_set_room_code(p_code text, p_version bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  r lc_private.room%rowtype;
  requested_code text := trim(p_code);
begin
  select * into r
  from lc_private.room
  where singleton=true and admin_id=auth.uid()
  for update;
  if not found then raise exception 'ACCESS_DENIED'; end if;
  if p_version is distinct from r.version then raise exception 'VERSION_CONFLICT'; end if;
  if requested_code is null or requested_code !~ '^[A-Za-z0-9_-]{3,32}$' then
    raise exception 'INVALID_ROOM_CODE';
  end if;

  if r.code is distinct from requested_code then
    update lc_private.room
      set code=requested_code, version=version+1
      where singleton=true;
    select * into r from lc_private.room where singleton=true;
    if r.code is distinct from requested_code then
      raise exception 'ROOM_CODE_TRIGGER_CONFLICT';
    end if;
  end if;
  return jsonb_build_object('code',r.code,'version',r.version);
end;
$$;
revoke all on function public.lc_set_room_code(text,bigint) from public, anon, authenticated;
grant execute on function public.lc_set_room_code(text,bigint) to authenticated;

-- Vo hieu hoa nut sinh ma ngau nhien tren cac ban web cu.
create or replace function public.lc_rotate()
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'MANUAL_CODE_REQUIRED';
end;
$$;
revoke all on function public.lc_rotate() from public, anon, authenticated;
grant execute on function public.lc_rotate() to authenticated;

commit;
