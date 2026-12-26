-- Chay mot lan trong Supabase SQL Editor (New snippet -> Run).
-- Giu nguyen bang diem, anh, bao luu va tai khoan.
begin;

create or replace function public.lc_rotate()
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  r lc_private.room%rowtype;
  v_base text;
  v_next text;
  v_number numeric;
begin
  select * into r
  from lc_private.room
  where singleton = true
    and admin_id = auth.uid()
  for update;
  if not found then
    raise exception 'ACCESS_DENIED';
  end if;

  if r.code ~ '^[0-9]{1,2}t[0-9]{1,2}(_[0-9]+)?$' then
    v_base := split_part(r.code, '_', 1);
    v_number := coalesce(nullif(split_part(r.code, '_', 2), '')::numeric, 1) + 1;
  else
    v_base := to_char(
      coalesce(
        to_timestamp((r.state->'current'->>'started')::double precision / 1000.0),
        now()
      ) at time zone 'Asia/Ho_Chi_Minh',
      'DD"t"MM'
    );
    v_number := 2;
  end if;

  v_next := v_base || '_' || v_number::text;
  update lc_private.room
  set code = v_next, version = version + 1
  where singleton = true;
  return v_next;
end;
$$;

revoke all on function public.lc_rotate() from public, anon, authenticated;
grant execute on function public.lc_rotate() to authenticated;

-- Neu ma phong da bi doi thanh chuoi ngau nhien, sua ngay ve ngay tao_2.
-- Khong thay doi ma hien tai neu da dung dinh dang.
update lc_private.room
set code = to_char(
      coalesce(
        to_timestamp((state->'current'->>'started')::double precision / 1000.0),
        now()
      ) at time zone 'Asia/Ho_Chi_Minh',
      'DD"t"MM'
    ) || '_2',
    version = version + 1
where singleton = true
  and code !~ '^[0-9]{1,2}t[0-9]{1,2}(_[0-9]+)?$';

commit;

